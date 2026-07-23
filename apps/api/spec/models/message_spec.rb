require "rails_helper"

RSpec.describe Message do
  # The DB backstop behind CampaignSendJob's non-atomic exists? guard: two racing
  # jobs must never double-message a customer from the same campaign.
  describe "one-campaign-message-per-contact index" do
    it "rejects a second campaign message to the same contact" do
      campaign = create(:campaign)
      contact = create(:contact, workspace: campaign.workspace)
      create(:message, workspace: campaign.workspace, campaign:, contact:)

      expect {
        # Savepoint keeps the test transaction usable after the PG violation.
        ActiveRecord::Base.transaction(requires_new: true) do
          create(:message, workspace: campaign.workspace, campaign:, contact:)
        end
      }.to raise_error(ActiveRecord::RecordNotUnique)
      expect(campaign.messages.where(contact_id: contact.id).count).to eq(1)
    end

    it "allows multiple non-campaign messages to the same contact" do
      contact = create(:contact)

      expect {
        2.times { create(:message, workspace: contact.workspace, contact:) }
      }.to change(contact.messages, :count).by(2)
    end
  end

  describe "#advance_status!" do
    it "moves the funnel forward" do
      message = create(:message, status: "queued")
      message.advance_status!("sent")
      expect(message.reload.status).to eq("sent")
      message.advance_status!("delivered")
      expect(message.reload.status).to eq("delivered")
      message.advance_status!("read")
      expect(message.reload.status).to eq("read")
    end

    it "never walks backwards on an out-of-order receipt" do
      message = create(:message, status: "read")
      message.advance_status!("delivered")
      expect(message.reload.status).to eq("read")
    end

    it "lets failed overwrite queued and sent (real send failures)" do
      %w[queued sent].each do |status|
        message = create(:message, status:)
        message.advance_status!("failed")
        expect(message.reload.status).to eq("failed"), "expected failed to overwrite #{status}"
      end
    end

    # Regression: Meta emits late/duplicate `failed` receipts; once a message is
    # delivered or read, a failure can't be true and must not regress the status.
    it "blocks a late failed after delivered or read" do
      Message::FAILURE_BLOCKED_AFTER.each do |status|
        message = create(:message, status:)
        message.advance_status!("failed")
        expect(message.reload.status).to eq(status), "expected failed to be blocked after #{status}"
      end
    end
  end
end
