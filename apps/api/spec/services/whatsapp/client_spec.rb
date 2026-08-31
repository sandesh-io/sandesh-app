require "rails_helper"

RSpec.describe Whatsapp::Client do
  describe ".for" do
    it "returns the mock for an unconfigured workspace" do
      expect(described_class.for(create(:workspace).default_phone_number)).to be_a(Whatsapp::MockClient)
    end

    it "returns the real client once credentials resolve" do
      expect(described_class.for(create(:workspace, :live).default_phone_number)).to be_a(described_class)
    end

    it "returns the real client when credentials come from env alone" do
      workspace = create(:workspace)
      with_env("WHATSAPP_ACCESS_TOKEN" => "env-token", "WHATSAPP_PHONE_NUMBER_ID" => "111") do
        expect(described_class.for(workspace.default_phone_number)).to be_a(described_class)
      end
    end

    it "returns the mock when a configured workspace is pinned with force_mock" do
      expect(described_class.for(create(:workspace, :live, force_mock: true).default_phone_number)).to be_a(Whatsapp::MockClient)
    end

    # The token is WABA-scoped, so "is this send real" is a property of the LINE.
    # Gated on the workspace, a second-WABA line got MockClient the moment the
    # primary token went away — and the campaign reported "sent" for a message
    # Meta never received.
    describe "a line on a second WABA" do
      let(:workspace) { create(:workspace, :live) }
      let!(:primary) { create(:waba, workspace:, access_token: "primary-token") }
      let(:second) { create(:waba, workspace:, primary: false, access_token: "second-token") }
      let(:line) { create(:phone_number, workspace:, waba: second) }

      it "sends for real on its own token even after the primary WABA loses its" do
        primary.update!(access_token: nil)
        workspace.update!(access_token: nil) # legacy column too — nothing left at workspace level

        expect(workspace.reload.live?).to be(false) # the workspace-level answer, still "mock"
        expect(described_class.for(line)).to be_a(described_class)
      end

      # Failing visibly beats simulating: a real client with no token gets Meta's
      # 190 and flags the connection, where the mock would invent a delivery.
      it "does not fall back to the mock when its own token is missing inside a live workspace" do
        second.update!(access_token: nil)

        expect(described_class.for(line)).to be_a(described_class)
      end

      it "still honours force_mock — demo mode is workspace-wide" do
        workspace.update!(force_mock: true)

        expect(described_class.for(line)).to be_a(Whatsapp::MockClient)
      end
    end
  end

  describe "#send_template" do
    let(:workspace) { create(:workspace, :live, phone_number_id: "555001", access_token: "ws-secret") }
    let(:contact) { create(:contact, workspace:, wa_id: "61410001111", name: "Asha") }
    let(:template) { create(:message_template, workspace:) }

    it "POSTs the workspace's phone number id with the workspace token" do
      stub = stub_request(:post, "https://graph.facebook.com/v25.0/555001/messages")
        .with(headers: { "Authorization" => "Bearer ws-secret" })
        .to_return(status: 200, body: { messages: [ { id: "wamid.real.1" } ] }.to_json)

      result = described_class.for(workspace.default_phone_number).send_template(contact:, template:, values: [ "", "20%" ])

      expect(result.ok?).to be(true)
      expect(result.wa_message_id).to eq("wamid.real.1")
      expect(stub).to have_been_requested
    end

    it "substitutes the contact name for a blank first variable" do
      stub_request(:post, "https://graph.facebook.com/v25.0/555001/messages")
        .with(body: hash_including(
          "template" => hash_including(
            "components" => [ hash_including("parameters" => [
              { "type" => "text", "text" => "Asha" },
              { "type" => "text", "text" => "20%" }
            ]) ]
          )
        ))
        .to_return(status: 200, body: { messages: [ { id: "wamid.real.2" } ] }.to_json)

      expect(described_class.for(workspace.default_phone_number).send_template(contact:, template:, values: [ "", "20%" ]).ok?).to be(true)
    end

    # An authentication template Meta approved is still unsendable without the
    # OTP button parameter: Meta answers 132000 ("number of parameters does not
    # match"). The code goes in twice — body and button — and the header the
    # customer may have typed locally must not be sent at all.
    it "repeats the one-time code on the OTP button and sends no header" do
      template = create(:message_template, :authentication, workspace:, header_type: "text", header_text: "Code {{1}}")

      stub_request(:post, "https://graph.facebook.com/v25.0/555001/messages")
        .with(body: hash_including(
          "template" => hash_including(
            "components" => [
              { "type" => "body", "parameters" => [ { "type" => "text", "text" => "482913" } ] },
              { "type" => "button", "sub_type" => "url", "index" => "0",
                "parameters" => [ { "type" => "text", "text" => "482913" } ] }
            ]
          )
        ))
        .to_return(status: 200, body: { messages: [ { id: "wamid.otp.1" } ] }.to_json)

      result = described_class.for(workspace.default_phone_number)
        .send_template(contact:, template:, values: [ "482913" ])

      expect(result.ok?).to be(true)
    end

    it "maps Meta error codes to actionable copy and a retry verdict" do
      stub_request(:post, "https://graph.facebook.com/v25.0/555001/messages")
        .to_return(status: 400, body: { error: { code: 132_001, message: "(#132001) Template name does not exist" } }.to_json)

      result = described_class.for(workspace.default_phone_number).send_template(contact:, template:, values: [])
      expect(result.ok?).to be(false)
      expect(result.error_code).to eq(132_001)
      expect(result.error).to match(/sync your templates/)
      expect(result.retryable?).to be(false)
    end

    it "marks a rate limit retryable" do
      stub_request(:post, "https://graph.facebook.com/v25.0/555001/messages")
        .to_return(status: 429, body: { error: { code: 130_429, message: "Rate limit hit" } }.to_json)

      result = described_class.for(workspace.default_phone_number).send_template(contact:, template:, values: [])
      expect(result.retryable?).to be(true)
    end

    # A 5xx is Meta failing to answer, not Meta's answer. Before this the
    # unmapped code inside it read as a considered verdict and the send was
    # abandoned on the first attempt.
    it "retries an unmapped code that arrives inside a server error" do
      stub_request(:post, "https://graph.facebook.com/v25.0/555001/messages")
        .to_return(status: 503, body: { error: { code: 99_999, message: "Service unavailable" } }.to_json)

      result = described_class.for(workspace.default_phone_number).send_template(contact:, template:, values: [])
      expect(result.retryable?).to be(true)
      expect(result.error_code).to eq(99_999)
    end

    # "This number is not on WhatsApp" does not become true again because the
    # response envelope happened to say 500.
    it "still refuses to retry a documented-terminal code inside a server error" do
      stub_request(:post, "https://graph.facebook.com/v25.0/555001/messages")
        .to_return(status: 500, body: { error: { code: 131_026, message: "Undeliverable" } }.to_json)

      result = described_class.for(workspace.default_phone_number).send_template(contact:, template:, values: [])
      expect(result.retryable?).to be(false)
    end

    it "does not retry an unmapped code that arrives with a 400" do
      stub_request(:post, "https://graph.facebook.com/v25.0/555001/messages")
        .to_return(status: 400, body: { error: { code: 99_999, message: "Malformed" } }.to_json)

      result = described_class.for(workspace.default_phone_number).send_template(contact:, template:, values: [])
      expect(result.retryable?).to be(false)
    end

    it "fails cleanly (and retryably) instead of raising on a network timeout" do
      stub_request(:post, "https://graph.facebook.com/v25.0/555001/messages").to_timeout

      result = described_class.for(workspace.default_phone_number).send_template(contact:, template:, values: [])
      expect(result.ok?).to be(false)
      expect(result.error).to match(/Network error/)
      expect(result.retryable?).to be(true)
    end

    # A link button's variable is always {{1}} inside the button — Meta numbers
    # each component from 1 on its own — so the value cannot be read off the
    # placeholder. It comes from the slot after the body's two: values[2].
    it "sends header and dynamic URL-button parameters, not just the body's" do
      template.update!(
        header_type: "text", header_text: "Deal for {{1}}",
        buttons: [
          { "type" => "quick_reply", "text" => "Stop" },
          { "type" => "url", "text" => "Track", "url" => "https://example.com/offer/{{1}}" }
        ]
      )

      stub = stub_request(:post, "https://graph.facebook.com/v25.0/555001/messages")
        .with { |req|
          components = JSON.parse(req.body).dig("template", "components")
          header = components.find { |c| c["type"] == "header" }
          button = components.find { |c| c["type"] == "button" }
          body = components.find { |c| c["type"] == "body" }
          header&.dig("parameters", 0, "text") == "Asha" &&
            body["parameters"].length == 2 &&
            button&.dig("sub_type") == "url" && button["index"] == "1" &&
            button.dig("parameters", 0, "text") == "spring-4821"
        }
        .to_return(status: 200, body: { messages: [ { id: "wamid.real.3" } ] }.to_json)

      described_class.for(workspace.default_phone_number).send_template(contact:, template:, values: [ "", "20%", "spring-4821" ])
      expect(stub).to have_been_requested
    end

    it "sends no button parameters for a static link" do
      template.update!(buttons: [ { "type" => "url", "text" => "Shop", "url" => "https://example.com/sale" } ])

      stub = stub_request(:post, "https://graph.facebook.com/v25.0/555001/messages")
        .with { |req| JSON.parse(req.body).dig("template", "components").none? { |c| c["type"] == "button" } }
        .to_return(status: 200, body: { messages: [ { id: "wamid.real.4" } ] }.to_json)

      described_class.for(workspace.default_phone_number).send_template(contact:, template:, values: [ "", "20%" ])
      expect(stub).to have_been_requested
    end

    # The body's {{1}} falls back to the contact's name when left blank. A link
    # suffix must not: appending a customer's name to a tracking URL is a
    # broken link, not a personalised one.
    it "never falls back to the contact name for a link suffix" do
      template.update!(
        body: "Your order has shipped. Reply STOP to opt out.",
        buttons: [ { "type" => "url", "text" => "Track", "url" => "https://example.com/track/{{1}}" } ]
      )

      stub = stub_request(:post, "https://graph.facebook.com/v25.0/555001/messages")
        .with { |req|
          components = JSON.parse(req.body).dig("template", "components")
          components.none? { |c| c["type"] == "body" } &&
            components.find { |c| c["type"] == "button" }.dig("parameters", 0, "text") == ""
        }
        .to_return(status: 200, body: { messages: [ { id: "wamid.real.5" } ] }.to_json)

      described_class.for(workspace.default_phone_number).send_template(contact:, template:, values: [])
      expect(stub).to have_been_requested
    end
  end

  describe "#mark_read" do
    let(:workspace) { create(:workspace, :live, phone_number_id: "555001", access_token: "ws-secret") }

    it "POSTs a read status for the message" do
      stub = stub_request(:post, "https://graph.facebook.com/v25.0/555001/messages")
        .with(body: hash_including("status" => "read", "message_id" => "wamid.in.1"))
        .to_return(status: 200, body: { success: true }.to_json)

      expect(described_class.for(workspace.default_phone_number).mark_read("wamid.in.1").ok?).to be(true)
      expect(stub).to have_been_requested
    end
  end

  # Meta publishes no expiry for a business integration system user token, so a
  # rejected send IS the expiry signal (docs/TECH_PROVIDER.md).
  describe "a token Meta rejects" do
    let(:workspace) { create(:workspace, :live, phone_number_id: "555001", access_token: "ws-secret") }
    let(:contact) { create(:contact, workspace:) }
    let!(:owner) { create(:user, workspace:, role: "owner") }

    before do
      stub_request(:post, "https://graph.facebook.com/v25.0/555001/messages")
        .to_return(status: 401, body: {
          error: { code: 190, message: "Error validating access token: Session has expired" }
        }.to_json)
    end

    it "flags the connection lost and tells the owner, instead of failing message by message" do
      result = described_class.for(workspace.default_phone_number).send_text(contact:, body: "hi")

      expect(result.ok?).to be(false)
      expect(workspace.reload.connection_state).to eq("connection_lost")
      expect(owner.notifications.last.title).to eq("WhatsApp connection lost")
    end

    it "notifies once, not once per message in a blast" do
      client = described_class.for(workspace.default_phone_number)
      3.times { client.send_text(contact:, body: "hi") }

      expect(owner.notifications.where(title: "WhatsApp connection lost").count).to eq(1)
    end
  end

  # The token is WABA-scoped, so a 190 says THIS account's token is finished —
  # not the tenant's. Recorded on the workspace, a second WABA's outage landed on
  # the wrong row and was swallowed whenever the primary was already lost.
  describe "a token Meta rejects on a second WABA's line" do
    let(:workspace) { create(:workspace, :live, phone_number_id: "555001", access_token: "ws-secret") }
    let!(:primary) { create(:waba, workspace:, connection_status: "connected") }
    let(:second) { create(:waba, workspace:, primary: false, access_token: "second-secret", connection_status: "connected") }
    let(:line) { create(:phone_number, workspace:, waba: second, meta_phone_number_id: "555888") }
    let(:contact) { create(:contact, workspace:) }
    let!(:owner) { create(:user, workspace:, role: "owner") }

    before do
      stub_request(:post, "https://graph.facebook.com/v25.0/555888/messages")
        .to_return(status: 401, body: {
          error: { code: 190, message: "Error validating access token: Session has expired" }
        }.to_json)
    end

    it "flags that WABA and leaves the rest of the tenant connected" do
      described_class.for(line).send_text(contact:, body: "hi")

      expect(second.reload.connection_status).to eq("connection_lost")
      expect(primary.reload.connection_status).to eq("connected")
      expect(workspace.reload.connection_state).to eq("connected")
    end

    it "still records the loss when the workspace was already flagged lost" do
      workspace.connection_lost!("the primary token died earlier")

      described_class.for(line).send_text(contact:, body: "hi")

      expect(second.reload.connection_status).to eq("connection_lost")
      expect(owner.notifications.where(title: "WhatsApp connection lost").count).to eq(1)
    end
  end

  it "mock workspaces never touch the network" do
    workspace = create(:workspace)
    contact = create(:contact, workspace:)
    result = described_class.for(workspace.default_phone_number).send_text(contact:, body: "hi")
    expect(result.ok?).to be(true)
    expect(result.wa_message_id).to start_with("wamid.mock.")
    # WebMock.disable_net_connect! makes any real HTTP attempt raise — reaching
    # here proves no request was made.
  end
end
