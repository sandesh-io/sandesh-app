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
      }.to have_enqueued_job(described_class).with(campaign.id, contact.id) # rescheduled, not failed
      expect(campaign.messages.count).to eq(0) # idempotency guard lets the retry re-send
    end

    # Meta throttles the sender/recipient PAIR on 131056, so returning in a few
    # seconds is the behaviour being throttled. The delay has to come from the
    # code, which is why the reschedule is explicit rather than a retry_on
    # wait: proc — that proc only ever sees the attempt number.
    it "waits far longer on a per-recipient throttle than on a throughput limit" do
      stub_request(:post, endpoint)
        .to_return(status: 429, body: { error: { code: 131_056, message: "pair rate limit" } }.to_json)

      expect { described_class.perform_now(campaign.id, contact.id) }
        .to have_enqueued_job(described_class)
        .at(a_value >= Whatsapp::Error::SLOW_RETRY[131_056].from_now)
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

  # The transport gate and the receipt simulation have to ask the same question
  # about the same line. Asked of the workspace, a real send from a second-WABA
  # line collected invented delivered/read receipts on top of Meta's own.
  describe "a campaign line on a second WABA" do
    let(:workspace) { create(:workspace) }
    let!(:primary) { create(:waba, workspace:) } # no workspace-level credentials at all
    let(:second) { create(:waba, workspace:, primary: false, access_token: "second-token") }
    let!(:line) do
      create(:phone_number, workspace:, waba: second, purpose: "campaign", meta_phone_number_id: "555777")
    end

    before { primary.update!(access_token: nil) }

    it "sends on the line's own token and simulates nothing" do
      stub = stub_request(:post, "https://graph.facebook.com/v25.0/555777/messages")
        .with(headers: { "Authorization" => "Bearer second-token" })
        .to_return(status: 200, body: { messages: [ { id: "wamid.second.1" } ] }.to_json)

      described_class.perform_now(campaign.id, contact.id)

      expect(stub).to have_been_requested
      expect(campaign.messages.sole).to have_attributes(status: "sent", wa_message_id: "wamid.second.1",
                                                        phone_number_id: line.id)
      expect(MockLifecycleJob).not_to have_been_enqueued
    end
  end

  # GoodJob enforces these limits only under its own adapter, and the suite
  # runs on the :test adapter — so what is testable here is the thing that
  # actually goes wrong: the key that decides who shares a budget, and the
  # rescue order that decides whether a throttled job survives.
  describe "fair sharing between tenants" do
    let(:waba) { create(:waba, workspace:) }

    it "keys on the sending line's WABA" do
      line = create(:phone_number, workspace:, waba:)
      campaign.update!(phone_number: line)

      expect(described_class.concurrency_key(campaign.id)).to eq("campaign-sends:waba:#{waba.id}")
    end

    # Meta scopes throughput to the account, so two WABAs are two independent
    # budgets even inside one workspace — sharing a key would throttle a tenant
    # against itself.
    it "gives a second WABA on the same workspace its own budget" do
      second = create(:waba, workspace:, primary: false)
      first_line = create(:phone_number, workspace:, waba:)
      second_line = create(:phone_number, workspace:, waba: second)
      other = create(:campaign, workspace:, phone_number: second_line)
      campaign.update!(phone_number: first_line)

      expect(described_class.concurrency_key(campaign.id))
        .not_to eq(described_class.concurrency_key(other.id))
    end

    # The pre-asset-graph fallback chain is still live. A blank key would
    # disable the throttle silently, which is worse than a coarser one.
    it "falls back to the workspace when the line has no WABA link" do
      campaign.update!(phone_number: create(:phone_number, workspace:, waba: nil))

      expect(described_class.concurrency_key(campaign.id)).to eq("campaign-sends:workspace:#{workspace.id}")
    end

    it "falls back to the workspace when the campaign pinned no line at all" do
      expect(described_class.concurrency_key(campaign.id)).to eq("campaign-sends:workspace:#{workspace.id}")
    end

    # Deleted rows must not share a bucket with live ones.
    it "gives a vanished campaign a key of its own" do
      expect(described_class.concurrency_key(-1)).to eq("campaign-sends:unknown:-1")
    end

    # ConcurrencyExceededError descends from StandardError, and Rails resolves
    # a raised error by walking rescue_handlers in REVERSE registration order —
    # last declaration wins. If the generic three-attempt rule won this lookup,
    # a job merely waiting its turn would exhaust its budget and be discarded,
    # losing sends under exactly the load the throttle exists to survive. So
    # the assertion has to walk the list the same direction Rails does.
    it "retries a throttled job forever instead of spending its attempt budget" do
      throttled = GoodJob::ActiveJobExtensions::Concurrency::ConcurrencyExceededError
      matched = described_class.rescue_handlers.reverse_each.find { |klass, _| throttled <= klass.constantize }

      expect(matched.first).to eq(throttled.name)
      # And the winner must be OUR declaration, not the one GoodJob registers
      # when the module is included — that one is first in the list, so a
      # forward search would pass even with the guard deleted.
      expect(described_class.rescue_handlers.last.first).to eq(throttled.name)
    end
  end
end
