require "rails_helper"

RSpec.describe CampaignSendJob do
  let(:workspace) { create(:workspace) }
  let(:template) { create(:message_template, workspace:) }
  let(:campaign) do
    create(:campaign, workspace:, message_template: template).tap { |c| c.update!(status: "sending", total_count: 1) }
  end
  let(:contact) { create(:contact, workspace:) }

  it "sends, records the message, bumps counters, completes the campaign" do
    described_class.perform_now(campaign.id, contact.id)

    message = campaign.messages.sole
    expect(message).to have_attributes(direction: "outbound", status: "sent")
    expect(message.wa_message_id).to start_with("wamid.mock.")
    expect(campaign.reload).to have_attributes(sent_count: 1, status: "completed")
  end

  it "is idempotent — a retry does not send twice" do
    described_class.perform_now(campaign.id, contact.id)
    expect { described_class.perform_now(campaign.id, contact.id) }.not_to change(Message, :count)
    expect(campaign.reload.sent_count).to eq(1)
  end

  it "skips contacts whose consent changed after enqueue" do
    contact.opt_out!
    described_class.perform_now(campaign.id, contact.id)
    expect(campaign.messages.count).to eq(0)
  end
end
