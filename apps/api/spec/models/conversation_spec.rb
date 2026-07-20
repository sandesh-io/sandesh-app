require "rails_helper"

RSpec.describe Conversation do
  let(:workspace) { create(:workspace) }
  let(:contact) { create(:contact, workspace:) }

  describe "auto-touch from messages" do
    it "creates a conversation on an inbound message and sets last_customer_at" do
      expect {
        create(:message, workspace:, contact:, direction: "inbound", body: "Hi")
      }.to change(Conversation, :count).by(1)
      convo = workspace.conversations.sole
      expect(convo.last_customer_at).to be_present
    end

    it "does NOT spawn a thread for a bulk campaign send" do
      template = create(:message_template, workspace:)
      campaign = create(:campaign, workspace:, message_template: template)
      expect {
        create(:message, workspace:, contact:, campaign:, direction: "outbound", body: "Promo")
      }.not_to change(Conversation, :count)
    end

    it "reopens a resolved conversation when the customer replies" do
      convo = workspace.conversations.create!(contact:, status: "resolved", resolved_at: 1.hour.ago)
      create(:message, workspace:, contact:, direction: "inbound", body: "Actually, one more thing")
      expect(convo.reload.status).to eq("open")
    end
  end

  describe "#unread_count" do
    it "counts inbound messages after the agent's last read" do
      convo = workspace.conversations.create!(contact:, agent_read_at: 1.hour.ago)
      create(:message, workspace:, contact:, direction: "inbound", body: "new 1", created_at: 1.minute.ago)
      create(:message, workspace:, contact:, direction: "inbound", body: "new 2", created_at: 30.seconds.ago)
      expect(convo.reload.unread_count).to eq(2)
    end
  end

  describe "#effective_status" do
    it "reports open once a snooze timer has passed" do
      convo = workspace.conversations.create!(contact:, status: "snoozed", snooze_until: 1.minute.ago)
      expect(convo.effective_status).to eq("open")
    end
  end
end
