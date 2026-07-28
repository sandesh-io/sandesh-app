require "rails_helper"

RSpec.describe MockLifecycleJob do
  let(:workspace) { create(:workspace) }
  let(:campaign) { create(:campaign, workspace:) }
  let(:contact) { create(:contact, workspace:) }
  let(:message) do
    create(:message, workspace:, campaign:, contact:, status: "sent",
                     wa_message_id: "wamid.mock.#{SecureRandom.hex(4)}")
  end

  # Regression: the counter must follow what advance_status! actually changed.
  # A duplicate run (job retry) is a status no-op, so bumping regardless would
  # inflate delivered_count past the campaign's own total.
  it "bumps delivered_count once even when the delivered stage runs twice" do
    2.times { described_class.perform_now(message.id, :delivered) }

    expect(message.reload.status).to eq("delivered")
    expect(campaign.reload.delivered_count).to eq(1)
  end

  it "does not bump when a real receipt already advanced the message past the stage" do
    message.update!(status: "read")

    described_class.perform_now(message.id, :delivered)

    expect(message.reload.status).to eq("read") # forward-only, no regression
    expect(campaign.reload.delivered_count).to eq(0)
  end

  describe ":reply stage" do
    # Deterministic wa_message_id means a retry finds the reply it already created
    # instead of minting a duplicate and double-bumping replied_count.
    it "creates one inbound reply and bumps replied_count once across retries" do
      stub_const("MockLifecycleJob::REPLIES", [ "Thank you!" ]) # no randomness, no accidental STOP

      2.times { described_class.perform_now(message.id, :reply) }

      replies = workspace.messages.inbound.where(wa_message_id: "wamid.mock.reply.#{message.id}")
      expect(replies.sole.body).to eq("Thank you!")
      expect(campaign.reload.replied_count).to eq(1)
      expect(contact.reload.opt_in_status).to eq("opted_in") # "Thank you!" is not an opt-out
    end
  end

  # Without a Meta account this stage is the only way a customer reaction is
  # reachable at all. It must stay idempotent like every other stage.
  describe ":reaction stage" do
    it "adds one customer reaction and replaces it on a retry" do
      stub_const("MockLifecycleJob::REACTIONS", [ "👍" ])
      2.times { described_class.perform_now(message.id, :reaction) }

      expect(message.reactions.sole).to have_attributes(actor: "contact", emoji: "👍")
    end

    it "never reacts to a message the customer sent us" do
      inbound = create(:message, workspace:, contact:, direction: "inbound", status: "delivered", body: "hi")

      described_class.perform_now(inbound.id, :reaction)

      expect(inbound.reactions).to be_empty
    end
  end
end
