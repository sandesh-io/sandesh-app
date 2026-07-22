require "rails_helper"

RSpec.describe WebhookProcessJob do
  let(:workspace) { create(:workspace, phone_number_id: "PN123") }

  def inbound_payload(from:, body:, id: "wamid.#{SecureRandom.hex(6)}", profile_name: nil)
    {
      "entry" => [ {
        "changes" => [ {
          "value" => {
            "metadata" => { "phone_number_id" => workspace.phone_number_id },
            "contacts" => [ { "wa_id" => from, "profile" => { "name" => profile_name } }.compact ],
            "messages" => [ { "from" => from, "id" => id, "type" => "text", "text" => { "body" => body } } ]
          }
        } ]
      } ]
    }
  end

  def run(payload)
    event = WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload:)
    described_class.perform_now(event.id)
  end

  it "stores an inbound reply from a known contact and opens the 24h window" do
    contact = create(:contact, workspace:, wa_id: "6141000999", last_inbound_at: nil)
    run(inbound_payload(from: "6141000999", body: "What's the price?"))

    expect(contact.messages.inbound.sole.body).to eq("What's the price?")
    expect(contact.reload.window_open?).to be(true)
  end

  # The regression: a reply from a number we never imported must NOT be dropped.
  it "auto-creates a contact when an unknown number replies" do
    expect {
      run(inbound_payload(from: "9779823430360", body: "Hi, is this available?", profile_name: "Rajnita"))
    }.to change(workspace.contacts, :count).by(1)

    contact = workspace.contacts.find_by(wa_id: "9779823430360")
    expect(contact).to have_attributes(name: "Rajnita", opt_in_status: "unknown")
    expect(contact.messages.inbound.sole.body).to eq("Hi, is this available?")
    expect(contact.window_open?).to be(true)
  end

  it "names an unknown sender by number when Meta sends no profile name" do
    run(inbound_payload(from: "9779823430360", body: "Hello"))
    expect(workspace.contacts.find_by(wa_id: "9779823430360").name).to eq("+9779823430360")
  end

  # Regression: a simulated/demo inbound (injected locally) must NOT open a real 24h
  # window on a live workspace. It has no counterpart on Meta, so any free-form reply the
  # phantom window unlocks is accepted-but-never-delivered. See Message.simulated_wa_id?.
  it "ignores a simulated inbound on a live workspace (no phantom window)" do
    live = create(:workspace, :live, phone_number_id: "PNLIVE")
    contact = create(:contact, workspace: live, wa_id: "9779851177326", last_inbound_at: nil)

    event = WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload: {
      "entry" => [ { "changes" => [ { "value" => {
        "metadata" => { "phone_number_id" => "PNLIVE" },
        "messages" => [ { "from" => "9779851177326", "id" => "wamid.sim.price1", "type" => "text", "text" => { "body" => "price kati ho?" } } ]
      } } ] } ]
    })
    described_class.perform_now(event.id)

    expect(contact.reload.window_open?).to be(false)
    expect(contact.messages.inbound.count).to eq(0)
  end

  it "still stores a simulated inbound on a mock workspace (demo mode)" do
    # mock is the factory default — the simulation tooling must keep working for demos.
    contact = create(:contact, workspace:, wa_id: "9779851177326", last_inbound_at: nil)
    run(inbound_payload(from: "9779851177326", body: "price kati ho?", id: "wamid.sim.price1"))

    expect(contact.reload.window_open?).to be(true)
    expect(contact.messages.inbound.count).to eq(1)
  end

  it "honours STOP by opting the contact out" do
    contact = create(:contact, workspace:, wa_id: "6141000999", opt_in_status: "opted_in")
    run(inbound_payload(from: "6141000999", body: "STOP"))
    expect(contact.reload.opt_in_status).to eq("opted_out")
  end

  describe "tenant routing" do
    it "never guesses a tenant for an unknown phone_number_id — acked, no workspace touched" do
      workspace # the would-be Workspace.first
      payload = inbound_payload(from: "9779800000001", body: "hello")
      payload["entry"][0]["changes"][0]["value"]["metadata"]["phone_number_id"] = "PN_NOBODY"

      event = WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload:)
      expect { described_class.perform_now(event.id) }
        .to not_change(Contact, :count)
        .and not_change(Message, :count)

      event.reload
      expect(event.processed_at).to be_present # acked — Meta must not keep retrying
      expect(event.processing_error).to include("PN_NOBODY")
    end

    it "still processes delivery receipts alongside an unroutable change" do
      message = create(:message, workspace:, status: "sent", wa_message_id: "wamid.out1")
      event = WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload: {
        "entry" => [ { "changes" => [ { "value" => {
          "metadata" => { "phone_number_id" => "PN_NOBODY" },
          "statuses" => [ { "id" => "wamid.out1", "status" => "delivered" } ]
        } } ] } ]
      })

      described_class.perform_now(event.id)
      expect(message.reload.status).to eq("delivered")
    end
  end

  describe "template status updates" do
    def status_event(event_name, template_id, reason: nil)
      WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload: {
        "entry" => [ { "changes" => [ {
          "field" => "message_template_status_update",
          "value" => { "event" => event_name, "message_template_id" => template_id, "reason" => reason }.compact
        } ] } ]
      })
    end

    it "drives a template pending → approved → rejected from Meta's verdicts" do
      template = create(:message_template, workspace:, status: "pending", meta_template_id: "meta-77")

      described_class.perform_now(status_event("APPROVED", "meta-77").id)
      expect(template.reload).to have_attributes(status: "approved", rejected_reason: nil)

      described_class.perform_now(status_event("REJECTED", "meta-77", reason: "INVALID_FORMAT").id)
      expect(template.reload).to have_attributes(status: "rejected", rejected_reason: "INVALID_FORMAT")
    end

    it "records the pause reason so the UI can explain it" do
      template = create(:message_template, workspace:, status: "approved", meta_template_id: "meta-88")

      described_class.perform_now(status_event("PAUSED", "meta-88", reason: "Negative feedback").id)
      expect(template.reload).to have_attributes(status: "paused", rejected_reason: "Negative feedback")
    end

    it "ignores verdicts for unknown templates without erroring" do
      event = status_event("APPROVED", "meta-nobody")
      described_class.perform_now(event.id)
      expect(event.reload.processed_at).to be_present
      expect(event.processing_error).to be_nil
    end
  end

  it "is idempotent — a re-delivered inbound is not stored twice" do
    payload = inbound_payload(from: "6141000999", body: "hey", id: "wamid.fixed")
    create(:contact, workspace:, wa_id: "6141000999")

    run(payload)
    run(payload)

    expect(workspace.messages.inbound.where(wa_message_id: "wamid.fixed").count).to eq(1)
  end
end
