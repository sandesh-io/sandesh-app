require "rails_helper"

RSpec.describe Observability::WabaHealth do
  let(:workspace) { create(:workspace) }
  let(:waba) { create(:waba, workspace:, connection_status: "connected") }
  let(:line) { create(:phone_number, workspace:, waba:) }
  let(:contact) { create(:contact, workspace:) }

  def report = described_class.for(waba)

  def send_message(status:, at: 1.hour.ago, direction: "outbound", on: line)
    create(:message, workspace:, contact:, phone_number: on, direction:, status:, created_at: at)
  end

  def webhook(event_at:, processed_at:, on: waba, created_at: 1.hour.ago)
    WebhookEvent.create!(dedupe_key: SecureRandom.hex, payload: { "entry" => [] },
                         waba_id: on&.id, event_at:, processed_at:, created_at:)
  end

  describe "sends" do
    it "counts outbound messages on this account's lines by status" do
      send_message(status: "delivered")
      send_message(status: "delivered")
      send_message(status: "failed")

      expect(report[:sends]).to include(total: 3, delivered: 2, failed: 1, failure_rate: 0.333)
    end

    # A line belongs to a WABA the same way credentials resolve. Counting a
    # second account's failures here would send an operator after the wrong
    # tenant.
    it "ignores lines belonging to another WABA" do
      other = create(:waba, workspace:, primary: false)
      send_message(status: "failed", on: create(:phone_number, workspace:, waba: other))

      expect(report[:sends][:total]).to be_zero
    end

    it "ignores sends older than the window" do
      send_message(status: "delivered", at: 3.days.ago)

      expect(report[:sends][:total]).to be_zero
    end

    # Zero would make an idle account look better than a measured one.
    it "reports no failure rate at all when nothing was sent" do
      expect(report[:sends][:failure_rate]).to be_nil
    end

    it "warns when a fifth of sends failed" do
      4.times { send_message(status: "failed") }
      send_message(status: "delivered")

      expect(report[:warnings]).to include(/80% of sends failed/)
      expect(report[:healthy]).to be(false)
    end
  end

  describe "webhooks" do
    it "reports lag percentiles from Meta's clock to ours" do
      webhook(event_at: 100.seconds.ago, processed_at: 90.seconds.ago)
      webhook(event_at: 100.seconds.ago, processed_at: 80.seconds.ago)
      webhook(event_at: 100.seconds.ago, processed_at: 40.seconds.ago)

      expect(report[:webhooks]).to include(received: 3, measured: 3, lag_p50: 20, lag_max: 60)
    end

    # An unmeasured event must not read as a fast one.
    it "counts an unanchored event as received but not measured" do
      webhook(event_at: nil, processed_at: 1.minute.ago)

      expect(report[:webhooks]).to include(received: 1, measured: 0, lag_p50: nil)
    end

    # A number that only grows is the clearest sign the worker is wedged.
    it "warns about events that never finished processing" do
      webhook(event_at: 1.minute.ago, processed_at: nil)

      expect(report[:webhooks][:unprocessed]).to eq(1)
      expect(report[:warnings]).to include(/1 webhook never finished/)
    end

    it "warns when the inbox is visibly behind" do
      3.times { webhook(event_at: 10.minutes.ago, processed_at: 1.minute.ago) }

      expect(report[:warnings]).to include(/behind at p95/)
    end

    it "ignores another account's webhooks" do
      webhook(event_at: 1.minute.ago, processed_at: Time.current, on: create(:waba, workspace:, primary: false))

      expect(report[:webhooks][:received]).to be_zero
    end
  end

  describe "connection" do
    # The whole reason the history exists: this WABA reads as connected right
    # now, and the overnight flap is the answer to why the campaign failed.
    it "surfaces a flap that has already recovered" do
      waba.connection_lost!("token revoked")
      waba.connection_restored!

      expect(report[:connection]).to include(status: "connected", losses_in_window: 1)
      expect(report[:warnings]).to include(/dropped 1× in the last 24h/)
    end

    it "lists recent transitions newest first, with Meta's reason" do
      waba.connection_lost!("Meta disabled this account.")

      expect(report[:connection][:recent_transitions].first)
        .to include(from: "connected", to: "connection_lost", reason: "Meta disabled this account.")
    end

    it "warns plainly when the account is not connected at all" do
      waba.connection_lost!("token revoked")

      expect(report[:warnings].first).to match(/Not connected/)
    end

    it "is healthy and silent when nothing is wrong" do
      send_message(status: "delivered")
      webhook(event_at: 30.seconds.ago, processed_at: 29.seconds.ago)

      expect(report).to include(healthy: true, warnings: [])
    end
  end

  describe ".fleet" do
    it "puts unhealthy accounts first and leaves simulated ones out" do
      create(:waba, workspace: create(:workspace), waba_id: "mock-demo")
      broken = create(:waba, workspace: create(:workspace), connection_status: "connection_lost")
      waba # healthy

      fleet = described_class.fleet

      expect(fleet.map { |r| r[:waba_id] }).to eq([ broken.id, waba.id ])
    end
  end
end
