require "rails_helper"

RSpec.describe WebhookProcessJob do
  let(:workspace) { create(:workspace, phone_number_id: "PN123") }

  def inbound_payload(from:, body:, id: "wamid.#{SecureRandom.hex(6)}", profile_name: nil)
    {
      "entry" => [{
        "changes" => [{
          "value" => {
            "metadata" => { "phone_number_id" => workspace.phone_number_id },
            "contacts" => [{ "wa_id" => from, "profile" => { "name" => profile_name } }.compact],
            "messages" => [{ "from" => from, "id" => id, "type" => "text", "text" => { "body" => body } }]
          }
        }]
      }]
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
    live = create(:workspace, phone_number_id: "PNLIVE", mode: "live")
    contact = create(:contact, workspace: live, wa_id: "9779851177326", last_inbound_at: nil)

    event = WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload: {
      "entry" => [{ "changes" => [{ "value" => {
        "metadata" => { "phone_number_id" => "PNLIVE" },
        "messages" => [{ "from" => "9779851177326", "id" => "wamid.sim.price1", "type" => "text", "text" => { "body" => "price kati ho?" } }]
      } }] }]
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

  it "is idempotent — a re-delivered inbound is not stored twice" do
    payload = inbound_payload(from: "6141000999", body: "hey", id: "wamid.fixed")
    create(:contact, workspace:, wa_id: "6141000999")

    run(payload)
    run(payload)

    expect(workspace.messages.inbound.where(wa_message_id: "wamid.fixed").count).to eq(1)
  end
end
