require "rails_helper"

RSpec.describe Whatsapp::Client do
  describe ".for" do
    it "returns the mock for an unconfigured workspace" do
      expect(described_class.for(create(:workspace))).to be_a(Whatsapp::MockClient)
    end

    it "returns the real client once credentials resolve" do
      expect(described_class.for(create(:workspace, :live))).to be_a(described_class)
    end

    it "returns the real client when credentials come from env alone" do
      workspace = create(:workspace)
      with_env("WHATSAPP_ACCESS_TOKEN" => "env-token", "WHATSAPP_PHONE_NUMBER_ID" => "111") do
        expect(described_class.for(workspace)).to be_a(described_class)
      end
    end

    it "returns the mock when a configured workspace is pinned with force_mock" do
      expect(described_class.for(create(:workspace, :live, force_mock: true))).to be_a(Whatsapp::MockClient)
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

      result = described_class.for(workspace).send_template(contact:, template:, values: [ "", "20%" ])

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

      expect(described_class.for(workspace).send_template(contact:, template:, values: [ "", "20%" ]).ok?).to be(true)
    end

    it "surfaces Meta's error message on failure" do
      stub_request(:post, "https://graph.facebook.com/v25.0/555001/messages")
        .to_return(status: 400, body: { error: { message: "(#132001) Template name does not exist" } }.to_json)

      result = described_class.for(workspace).send_template(contact:, template:, values: [])
      expect(result.ok?).to be(false)
      expect(result.error).to include("132001")
    end

    it "fails cleanly instead of raising on a network timeout" do
      stub_request(:post, "https://graph.facebook.com/v25.0/555001/messages").to_timeout

      result = described_class.for(workspace).send_template(contact:, template:, values: [])
      expect(result.ok?).to be(false)
      expect(result.error).to match(/Network error/)
    end
  end

  it "mock workspaces never touch the network" do
    workspace = create(:workspace)
    contact = create(:contact, workspace:)
    result = described_class.for(workspace).send_text(contact:, body: "hi")
    expect(result.ok?).to be(true)
    expect(result.wa_message_id).to start_with("wamid.mock.")
    # WebMock.disable_net_connect! makes any real HTTP attempt raise — reaching
    # here proves no request was made.
  end
end
