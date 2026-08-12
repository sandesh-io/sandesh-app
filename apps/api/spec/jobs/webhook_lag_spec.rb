require "rails_helper"

# Webhook lag is the only operational signal that cannot be reconstructed after
# the fact: once the row is written, nothing else remembers Meta's clock. These
# examples are about the stamps, not the routing — routing lives in
# webhook_process_job_spec.rb and still fails closed by phone number.
RSpec.describe "webhook lag capture" do
  let(:workspace) { create(:workspace, phone_number_id: "PNLAG1", waba_id: "WABALAG1") }
  let!(:waba) { create(:waba, workspace:, waba_id: "WABALAG1") }
  let(:line) { workspace.default_phone_number }

  def run(payload)
    event = WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload:)
    WebhookProcessJob.perform_now(event.id)
    event.reload
  end

  def inbound(timestamp:, waba_id: "WABALAG1")
    {
      "entry" => [ { "id" => waba_id, "changes" => [ { "value" => {
        "metadata" => { "phone_number_id" => "PNLAG1" },
        "contacts" => [ { "wa_id" => "6141000900" } ],
        "messages" => [ { "from" => "6141000900", "id" => "wamid.#{SecureRandom.hex(4)}",
                          "type" => "text", "text" => { "body" => "hi" },
                          "timestamp" => timestamp.to_i.to_s } ]
      } } ] } ]
    }
  end

  it "stamps the account and Meta's own timestamp on the event" do
    sent_at = 90.seconds.ago

    event = run(inbound(timestamp: sent_at))

    expect(event.waba_id).to eq(waba.id)
    expect(event.event_at).to be_within(1.second).of(sent_at)
    expect(event.lag_seconds).to be >= 90
  end

  # A batch that includes an old redelivery must not report hours of lag for
  # work that arrived seconds ago.
  it "anchors on the newest timestamp in the payload, not the oldest" do
    payload = inbound(timestamp: 2.hours.ago)
    payload["entry"][0]["changes"][0]["value"]["messages"] << {
      "from" => "6141000900", "id" => "wamid.#{SecureRandom.hex(4)}", "type" => "text",
      "text" => { "body" => "and again" }, "timestamp" => 10.seconds.ago.to_i.to_s
    }

    expect(run(payload).lag_seconds).to be < 60
  end

  # Clock skew must not flatten the measurement by reporting zero.
  it "records no anchor at all rather than a future one" do
    event = run(inbound(timestamp: 1.hour.from_now))

    expect(event.event_at).to be_nil
    expect(event.lag_seconds).to be_nil
  end

  # Meta's id, not ours: an unknown account is left unattributed rather than
  # guessed onto whichever tenant happens to be nearby.
  it "leaves the account blank when entry.id names a WABA we don't hold" do
    expect(run(inbound(timestamp: 1.minute.ago, waba_id: "SOMEONE-ELSE")).waba_id).to be_nil
  end

  it "measures nothing when Meta sent no timestamp" do
    payload = inbound(timestamp: 1.minute.ago)
    payload["entry"][0]["changes"][0]["value"]["messages"][0].delete("timestamp")

    event = run(payload)

    expect(event.event_at).to be_nil
    expect(WebhookEvent.measurable).not_to include(event)
  end
end
