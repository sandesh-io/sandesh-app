require "rails_helper"

# Which write paths announce themselves to the inbox, and which stay silent.
# The targeting rules live in broadcast_spec.rb; this file is about the hooks
# firing from the real paths — a webhook landing, a receipt advancing, a
# campaign blasting — because a missed hook is an inbox that silently stops
# updating for exactly one of them.
RSpec.describe "inbox realtime write paths" do
  let(:workspace) { create(:workspace, phone_number_id: "PNRT1") }
  let(:line) { workspace.default_phone_number }
  let(:stream) { Inbox::Broadcast.workspace_stream(workspace.id) }

  def run_webhook(payload)
    event = WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload:)
    WebhookProcessJob.perform_now(event.id)
  end

  def inbound_payload(from:, body:, id: "wamid.#{SecureRandom.hex(6)}")
    {
      "entry" => [ { "changes" => [ { "value" => {
        "metadata" => { "phone_number_id" => workspace.phone_number_id },
        "contacts" => [ { "wa_id" => from } ],
        "messages" => [ { "from" => from, "id" => id, "type" => "text", "text" => { "body" => body } } ]
      } } ] } ]
    }
  end

  def receipt_payload(id:, status:)
    {
      "entry" => [ { "changes" => [ { "value" => {
        "metadata" => { "phone_number_id" => workspace.phone_number_id },
        "statuses" => [ { "id" => id, "status" => status } ]
      } } ] } ]
    }
  end

  # The webhook opens the thread as well as storing the message, so the run
  # emits its conversation.updated too — capture rather than match a single
  # broadcast.
  describe "an inbound customer message" do
    def capture_broadcasts
      captured = []
      allow(ActionCable.server).to receive(:broadcast) { |stream_name, payload| captured << [ stream_name, payload ] }
      yield
      captured
    end

    it "broadcasts message.created to the workspace" do
      create(:contact, workspace:, wa_id: "6141000111")

      events = capture_broadcasts { run_webhook(inbound_payload(from: "6141000111", body: "still available?")) }

      expect(events).to include([ stream, hash_including(event: "message.created", direction: "inbound") ])
    end

    # The point of broadcasting after commit: a client that refetches on the
    # event must find the row the event names.
    it "names a conversation that already exists by the time the event lands" do
      create(:contact, workspace:, wa_id: "6141000112")

      events = capture_broadcasts { run_webhook(inbound_payload(from: "6141000112", body: "hi")) }

      created = events.map(&:last).find { |payload| payload[:event] == "message.created" }
      expect(Conversation.find_by(id: created[:conversation_id])).to be_present
    end
  end

  describe "a delivery receipt on a conversation message" do
    it "broadcasts message.status" do
      contact = create(:contact, workspace:, wa_id: "6141000113")
      workspace.conversations.create!(contact:, phone_number: line)
      create(:message, workspace:, contact:, phone_number: line,
                       status: "sent", wa_message_id: "wamid.rt.conv1")

      expect { run_webhook(receipt_payload(id: "wamid.rt.conv1", status: "delivered")) }
        .to have_broadcasted_to(stream).with { |data|
          expect(data["event"]).to eq("message.status")
          expect(data["status"]).to eq("delivered")
        }
    end
  end

  # A blast is not inbox activity, and one NOTIFY per recipient (three, counting
  # receipts) would flood the socket for every agent in the workspace.
  describe "campaign traffic" do
    let(:contact) { create(:contact, workspace:, wa_id: "6141000114", opt_in_status: "opted_in") }
    let(:campaign) { create(:campaign, workspace:) }

    before { workspace.conversations.create!(contact:, phone_number: line) }

    it "stays silent on an outbound send, even with the thread already open" do
      expect {
        create(:message, workspace:, contact:, phone_number: line, campaign:,
                         direction: "outbound", status: "sent", wa_message_id: "wamid.rt.camp1")
      }.not_to have_broadcasted_to(stream)
    end

    it "stays silent on its delivery receipt" do
      create(:message, workspace:, contact:, phone_number: line, campaign:,
                       direction: "outbound", status: "sent", wa_message_id: "wamid.rt.camp2")

      expect { run_webhook(receipt_payload(id: "wamid.rt.camp2", status: "delivered")) }
        .not_to have_broadcasted_to(stream)
    end

    # A customer replying to a blast IS the inbox's whole reason to exist, and
    # the reply carries the campaign id through the context link.
    it "still broadcasts an inbound message linked to the campaign" do
      expect {
        create(:message, workspace:, contact:, phone_number: line, campaign:,
                         direction: "inbound", body: "yes please")
      }.to have_broadcasted_to(stream).with { |data| expect(data["event"]).to eq("message.created") }
    end
  end

  describe "conversation changes" do
    let(:contact) { create(:contact, workspace:, wa_id: "6141000115") }
    let!(:conversation) { workspace.conversations.create!(contact:, phone_number: line) }

    it "broadcasts on assignment" do
      user = create(:user, workspace:, role: "member")

      expect { conversation.update!(assigned_user_id: user.id) }
        .to have_broadcasted_to(stream).with { |data| expect(data["event"]).to eq("conversation.updated") }
    end

    it "broadcasts on resolve" do
      expect { conversation.update!(status: "resolved") }
        .to have_broadcasted_to(stream)
    end

    # touch_window is an update_all: no callbacks, by design. The 24h window is
    # a send gate, not something another agent's list renders.
    it "stays silent when only the send window moves" do
      expect { Conversation.touch_window(conversation.id, Time.current) }
        .not_to have_broadcasted_to(stream)
    end
  end
end
