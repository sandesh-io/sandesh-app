require "rails_helper"

RSpec.describe AutoReplyJob do
  let(:workspace) { create(:workspace, auto_reply_enabled: true, auto_reply_rules: [ { "keywords" => [ "price" ], "reply" => "From $49!" } ]) }
  let(:contact) { create(:contact, workspace:, last_inbound_at: Time.current) }
  let(:inbound) { create(:message, workspace:, contact:, direction: "inbound", body: "price?", status: "delivered") }

  it "sends an automated reply and records it" do
    described_class.perform_now(inbound.id)

    reply = contact.messages.outbound.sole
    expect(reply).to have_attributes(automated: true, body: "From $49!", status: "sent")
  end

  it "does nothing when auto-reply is disabled" do
    workspace.update!(auto_reply_enabled: false)
    described_class.perform_now(inbound.id)
    expect(contact.messages.outbound.count).to eq(0)
  end

  it "stays silent on STOP" do
    stop = create(:message, workspace:, contact:, direction: "inbound", body: "STOP", status: "delivered")
    described_class.perform_now(stop.id)
    expect(contact.messages.outbound.count).to eq(0)
  end

  it "does not double-reply on retry" do
    described_class.perform_now(inbound.id)
    described_class.perform_now(inbound.id)
    expect(contact.messages.outbound.count).to eq(1)
  end

  it "stays silent when no rule matches and no LLM is configured" do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("ANTHROPIC_API_KEY").and_return(nil)
    allow(ENV).to receive(:[]).with("ANTHROPIC_AUTH_TOKEN").and_return(nil)

    other = create(:message, workspace:, contact:, direction: "inbound", body: "random question", status: "delivered")
    described_class.perform_now(other.id)
    expect(contact.messages.outbound.count).to eq(0)
  end
end
