require "rails_helper"

RSpec.describe Whatsapp::NumberDeregistration do
  let(:workspace) do
    create(:workspace, :live, waba_id: "9001", phone_number_id: "555001", access_token: "ws-secret")
  end
  let(:line) { create(:phone_number, workspace:, meta_phone_number_id: "555002", registered_at: 1.day.ago) }
  let(:endpoint) { "https://graph.facebook.com/v25.0/555002/deregister" }

  it "detaches the number from the Cloud API" do
    stub = stub_request(:post, endpoint)
      .with(headers: { "Authorization" => "Bearer ws-secret" },
            body: { messaging_product: "whatsapp" }.to_json)
      .to_return(status: 200, body: { success: true }.to_json)

    result = described_class.call(line)

    expect(stub).to have_been_requested.once
    expect(result.ok?).to be(true)
  end

  it "surfaces Meta's message on failure" do
    stub_request(:post, endpoint)
      .to_return(status: 400, body: { error: { message: "Number not registered." } }.to_json)

    result = described_class.call(line)

    expect(result.ok?).to be(false)
    expect(result.error).to match(/Number not registered/)
  end

  # Deregistering is about the number, not the row: no id means there is nothing
  # at Meta to detach, and the end state is already the one the caller wanted.
  it "succeeds without a call when the line carries no Meta id" do
    blank = create(:workspace).default_phone_number

    expect(described_class.call(blank).ok?).to be(true)
  end

  it "succeeds without a call on a simulated connection" do
    mock_line = create(:phone_number, meta_phone_number_id: "mock-phone-1")

    expect(described_class.call(mock_line).ok?).to be(true)
    # WebMock's disable_net_connect! proves nothing was attempted with the
    # fabricated token.
  end

  # Asked of the workspace, retiring a REAL second-WABA line reported success
  # without calling Meta — so the number stayed attached to the Cloud API and
  # could not be claimed anywhere else (roadmap 9i).
  it "really detaches a second account's line when the workspace's own credentials have gone" do
    primary = create(:waba, workspace:, waba_id: "9001", access_token: "primary-token")
    second = create(:waba, workspace:, waba_id: "9002", access_token: "second-token", primary: false)
    line.update!(waba: second)
    primary.update!(access_token: nil)
    workspace.update!(access_token: nil)
    stub = stub_request(:post, endpoint)
      .with(headers: { "Authorization" => "Bearer second-token" })
      .to_return(status: 200, body: { success: true }.to_json)

    expect(workspace.reload.live?).to be(false) # the workspace answer, still "mock"
    expect(described_class.call(line).ok?).to be(true)
    expect(stub).to have_been_requested.once
  end

  # A deregistration is never allowed to be the reason history disappears.
  it "touches no conversation or message" do
    stub_request(:post, endpoint).to_return(status: 200, body: {}.to_json)
    contact = create(:contact, workspace:)
    convo = workspace.conversations.create!(contact:, phone_number: line)

    described_class.call(line)

    expect(Conversation.exists?(convo.id)).to be(true)
    expect(line.reload).to be_persisted
  end
end
