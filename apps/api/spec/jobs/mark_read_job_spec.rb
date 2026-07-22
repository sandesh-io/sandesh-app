require "rails_helper"

RSpec.describe MarkReadJob do
  it "tells Meta the inbound was read on a live workspace" do
    workspace = create(:workspace, :live, phone_number_id: "555001", access_token: "tok")
    message = create(:message, workspace:, direction: "inbound", status: "delivered", wa_message_id: "wamid.in.5")

    stub = stub_request(:post, "https://graph.facebook.com/v25.0/555001/messages")
      .with(body: hash_including("status" => "read", "message_id" => "wamid.in.5"))
      .to_return(status: 200, body: { success: true }.to_json)

    described_class.perform_now(message.id)
    expect(stub).to have_been_requested
  end

  it "skips simulated messages — they have no counterpart on Meta" do
    workspace = create(:workspace, :live)
    message = create(:message, workspace:, direction: "inbound", status: "delivered", wa_message_id: "wamid.sim.abc")

    described_class.perform_now(message.id) # any network call would raise via WebMock
  end

  it "swallows a Meta refusal — read receipts are best-effort" do
    workspace = create(:workspace, :live, phone_number_id: "555001", access_token: "tok")
    message = create(:message, workspace:, direction: "inbound", status: "delivered", wa_message_id: "wamid.in.6")
    stub_request(:post, %r{graph\.facebook\.com}).to_return(status: 400, body: { error: { code: 100, message: "nope" } }.to_json)

    expect { described_class.perform_now(message.id) }.not_to raise_error
  end
end
