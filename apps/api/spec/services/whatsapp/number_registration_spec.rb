require "rails_helper"

RSpec.describe Whatsapp::NumberRegistration do
  let(:workspace) do
    create(:workspace, :live, waba_id: "9001", phone_number_id: "555001", access_token: "ws-secret")
  end
  let(:line) { create(:phone_number, workspace:, meta_phone_number_id: "555002") }
  let(:endpoint) { "https://graph.facebook.com/v25.0/555002/register" }

  # A number can exist at Meta, show a display number and a quality rating and
  # still send nothing until this call succeeds.
  it "registers the line on the Cloud API and records that it happened" do
    stub = stub_request(:post, endpoint)
      .with(headers: { "Authorization" => "Bearer ws-secret" },
            body: hash_including("messaging_product" => "whatsapp"))
      .to_return(status: 200, body: { success: true }.to_json)

    result = described_class.call(line)

    expect(stub).to have_been_requested.once
    expect(result.ok?).to be(true)
    expect(line.reload.registered_at).to be_present
  end

  # Nothing Sandesh can do server-side, so it becomes copy the customer can act
  # on rather than a retry.
  it "turns Meta's PIN rejection into an instruction" do
    stub_request(:post, endpoint)
      .to_return(status: 400, body: { error: { message: "PIN mismatch", code: 133_005 } }.to_json)

    result = described_class.call(line)

    expect(result.ok?).to be(false)
    expect(result.error).to match(/two-step verification off in WhatsApp Manager/)
    expect(line.reload.registered_at).to be_nil
  end

  it "refuses a line with no Meta id rather than guessing one" do
    blank = create(:workspace).default_phone_number

    expect(described_class.call(blank).error).to match(/no Meta phone number ID/)
  end

  it "leaves the row unregistered when Meta rejects the call" do
    stub_request(:post, endpoint)
      .to_return(status: 400, body: { error: { message: "Number not owned by this WABA." } }.to_json)

    expect(described_class.call(line).ok?).to be(false)
    expect(line.reload.registered_at).to be_nil
  end

  describe "a simulated connection" do
    let(:mock_line) { create(:phone_number, meta_phone_number_id: "mock-phone-1") }

    it "marks the fabricated line usable without touching Meta" do
      expect(described_class.call(mock_line).ok?).to be(true)
      expect(mock_line.reload).to have_attributes(meta_status: "CONNECTED")
      expect(mock_line.registered_at).to be_present
      # WebMock's disable_net_connect! proves the fabricated token opened no socket.
    end
  end

  # Registration is a call against the number's own WABA and Meta scopes the token
  # there, so both the gate and the credential are per LINE (roadmap 9i).
  describe "a line on a second WABA" do
    let!(:primary) { create(:waba, workspace:, waba_id: "9001", access_token: "primary-token") }
    let(:second) { create(:waba, workspace:, waba_id: "9002", access_token: "second-secret", primary: false) }
    let(:second_line) { create(:phone_number, workspace:, waba: second, meta_phone_number_id: "555888") }
    let(:second_endpoint) { "https://graph.facebook.com/v25.0/555888/register" }

    # Before this the POST went out on the PRIMARY WABA's token — a credential
    # that does not own this number.
    it "registers on that account's own token, never the primary's" do
      stub = stub_request(:post, second_endpoint)
        .with(headers: { "Authorization" => "Bearer second-secret" })
        .to_return(status: 200, body: { success: true }.to_json)

      expect(described_class.call(second_line).ok?).to be(true)
      expect(stub).to have_been_requested.once
    end

    # Whatsapp::Credentials refuses to let a non-primary WABA borrow the legacy
    # workspace columns, so there is genuinely nothing to send with. Saying so
    # beats sending on someone else's account.
    it "reports a missing token for the line rather than borrowing the primary's" do
      second.update!(access_token: nil)

      result = described_class.call(second_line)

      expect(result.ok?).to be(false)
      expect(result.error).to match(/No access token for this line/)
      expect(second_line.reload.registered_at).to be_nil
    end

    # The regression, and the sharpest of the mode gates: asked of the WORKSPACE,
    # this real line got `simulate` the moment the primary token went away —
    # registered_at and meta_status CONNECTED written for a registration Meta
    # never performed, so the UI called the line ready and every send failed at
    # Meta with nothing on the row to explain why.
    it "still calls Meta when the workspace's own credentials have gone" do
      primary.update!(access_token: nil)
      workspace.update!(access_token: nil)
      stub = stub_request(:post, second_endpoint)
        .with(headers: { "Authorization" => "Bearer second-secret" })
        .to_return(status: 200, body: { success: true }.to_json)

      expect(workspace.reload.live?).to be(false) # the workspace answer, still "mock"
      expect(described_class.call(second_line).ok?).to be(true)
      expect(stub).to have_been_requested.once
      expect(second_line.reload.meta_status).to be_nil # not the simulation's CONNECTED
    end
  end
end
