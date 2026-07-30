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

  # A personal line IS the routing decision (Design A): the customer chose to
  # message this member's number, so the thread is theirs regardless of the
  # workspace's inbox visibility.
  describe "personal-line routing" do
    it "auto-assigns a new inbound thread to the line's member, even on a shared inbox" do
      member = create(:user, workspace:, role: "member")
      line = create(:phone_number, workspace:, purpose: "personal", assigned_user: member)

      create(:message, workspace:, contact:, phone_number: line, direction: "inbound", body: "Hi")

      expect(workspace.inbox_visibility).to eq("shared")
      convo = workspace.conversations.find_by!(phone_number: line)
      expect(convo.assigned_user_id).to eq(member.id)
    end

    it "falls through when the assignee is disabled — the thread stays unassigned on a shared inbox" do
      member = create(:user, :disabled, workspace:, role: "member")
      line = create(:phone_number, workspace:, purpose: "personal", assigned_user: member)

      create(:message, workspace:, contact:, phone_number: line, direction: "inbound", body: "Hi")

      convo = workspace.conversations.find_by!(phone_number: line)
      expect(convo.assigned_user_id).to be_nil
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

  describe "phone-number scoping" do
    it "defaults to the workspace's line and seeds its window from the contact" do
      contact.update!(last_inbound_at: 1.hour.ago)
      convo = workspace.conversations.create!(contact:)

      expect(convo.phone_number).to eq(workspace.default_phone_number)
      expect(convo.window_open?).to be(true)
    end

    # Cross-line window leak (compliance review): with several lines the contact
    # anchor may have been earned on ANOTHER line — a new thread must not
    # inherit it, or free-form sends go out where Meta's timer never started.
    it "does not seed the window from the contact once the workspace has more than one line" do
      create(:phone_number, workspace:)
      contact.update!(last_inbound_at: 1.hour.ago)

      convo = workspace.conversations.create!(contact:)

      expect(convo.last_inbound_at).to be_nil
      expect(convo.window_open?).to be(false)
    end

    it "keeps one thread per (line, customer) — Meta's real conversation unit" do
      other_line = create(:phone_number, workspace:)
      create(:message, workspace:, contact:, direction: "inbound", body: "default line")
      create(:message, workspace:, contact:, phone_number: other_line, direction: "inbound", body: "other line")

      expect(workspace.conversations.count).to eq(2)
      default_convo = workspace.conversations.find_by(phone_number: workspace.default_phone_number)
      expect(default_convo.messages.sole.body).to eq("default line")
    end
  end

  describe "#window_open? / .touch_window" do
    let(:convo) { workspace.conversations.create!(contact:) }

    it "owns its window: closed until this thread's anchor is inside 24h" do
      expect(convo.window_open?).to be(false)

      Conversation.touch_window(convo.id, 25.hours.ago)
      expect(convo.reload.window_open?).to be(false)

      Conversation.touch_window(convo.id, 1.minute.ago)
      expect(convo.reload.window_open?).to be(true)
    end

    it "only ever advances — a retried old event cannot rewind the anchor" do
      newer = 1.hour.ago
      Conversation.touch_window(convo.id, newer)
      Conversation.touch_window(convo.id, 2.hours.ago)

      expect(convo.reload.last_inbound_at).to be_within(1.second).of(newer)
    end
  end
end
