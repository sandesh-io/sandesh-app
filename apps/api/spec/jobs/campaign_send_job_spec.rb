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

  # Quality-rating isolation: a bad blast must collect blocks on the dedicated
  # campaign line, never on a line live conversations depend on.
  it "sends from the dedicated campaign line when one exists, not the default" do
    campaign_line = create(:phone_number, workspace:, purpose: "campaign")

    described_class.perform_now(campaign.id, contact.id)

    message = campaign.messages.sole
    expect(message.phone_number).to eq(campaign_line)
    expect(message.phone_number).not_to eq(workspace.default_phone_number)
    expect(message.status).to eq("sent")
  end

  # Same kill-switch shape as a suspended workspace or a blocked template: the
  # pinned line was retired mid-blast, so Meta would refuse everything left.
  it "sends nothing once the pinned line is retired mid-blast" do
    line = create(:phone_number, workspace:)
    campaign.update!(phone_number: line)
    line.deactivate!

    expect { described_class.perform_now(campaign.id, contact.id) }.not_to change(Message, :count)
    expect(campaign.reload).to have_attributes(sent_count: 0, status: "sending")
  end

  it "is idempotent — a retry does not send twice" do
    described_class.perform_now(campaign.id, contact.id)
    expect { described_class.perform_now(campaign.id, contact.id) }.not_to change(Message, :count)
    expect(campaign.reload.sent_count).to eq(1)
  end

  it "sends nothing for a suspended workspace — the operator kill switch halts mid-send" do
    workspace.suspend!
    described_class.perform_now(campaign.id, contact.id)

    expect(campaign.messages.count).to eq(0)
    expect(campaign.reload.status).to eq("sending") # frozen, not silently completed
  end

  it "sends nothing once the template is blocked mid-send (operator take-down)" do
    template.block!("Prohibited product")
    described_class.perform_now(campaign.id, contact.id)

    expect(campaign.messages.count).to eq(0)
    expect(campaign.reload.status).to eq("sending") # frozen, like a suspension
  end

  it "skips contacts whose consent changed after enqueue" do
    contact.opt_out!
    described_class.perform_now(campaign.id, contact.id)
    expect(campaign.messages.count).to eq(0)
  end

  # Regression: total_count is the finish line finalize checks — a silent skip
  # would leave the campaign stuck in "sending" forever.
  it "shrinks the finish line for a consent skip so the campaign still finalizes" do
    contact.opt_out!
    described_class.perform_now(campaign.id, contact.id)
    expect(campaign.reload).to have_attributes(total_count: 0, status: "completed")
    expect(campaign.completed_at).to be_present
  end

  describe "live-mode Meta errors" do
    let(:workspace) { create(:workspace, :live, phone_number_id: "555001", access_token: "tok") }
    let(:endpoint) { "https://graph.facebook.com/v25.0/555001/messages" }

    it "records a terminal error as failed immediately — no retries burned" do
      stub = stub_request(:post, endpoint)
        .to_return(status: 400, body: { error: { code: 131_049, message: "frequency cap" } }.to_json)

      described_class.perform_now(campaign.id, contact.id)

      expect(stub).to have_been_requested.once
      message = campaign.messages.sole
      expect(message.status).to eq("failed")
      expect(message.error_message).to match(/marketing limit/)
      expect(campaign.reload).to have_attributes(failed_count: 1, status: "completed")
    end

    it "retries a rate limit, leaving no message recorded" do
      stub_request(:post, endpoint)
        .to_return(status: 429, body: { error: { code: 130_429, message: "rate limited" } }.to_json)

      expect {
        described_class.perform_now(campaign.id, contact.id)
      }.to have_enqueued_job(described_class).with(campaign.id, contact.id) # retry_on re-enqueues
      expect(campaign.messages.count).to eq(0) # idempotency guard lets the retry re-send
    end

    it "records the failure once retry attempts are exhausted" do
      stub_request(:post, endpoint)
        .to_return(status: 429, body: { error: { code: 130_429, message: "rate limited" } }.to_json)

      job = described_class.new(campaign.id, contact.id)
      allow(job).to receive(:executions).and_return(described_class::MAX_SEND_ATTEMPTS + 1)
      job.perform_now

      expect(campaign.messages.sole.status).to eq("failed")
      expect(campaign.reload.failed_count).to eq(1)
    end

    it "pauses the local template when Meta says it is out of sync" do
      stub_request(:post, endpoint)
        .to_return(status: 400, body: { error: { code: 132_001, message: "template missing" } }.to_json)

      described_class.perform_now(campaign.id, contact.id)

      expect(template.reload).to have_attributes(status: "paused")
      expect(template.rejected_reason).to match(/sync your templates/)
    end

    it "never enqueues the mock lifecycle for a live send" do
      stub_request(:post, endpoint).to_return(status: 200, body: { messages: [ { id: "wamid.real.9" } ] }.to_json)

      described_class.perform_now(campaign.id, contact.id)

      expect(campaign.messages.sole.wa_message_id).to eq("wamid.real.9")
      expect(MockLifecycleJob).not_to have_been_enqueued
    end
  end
end
