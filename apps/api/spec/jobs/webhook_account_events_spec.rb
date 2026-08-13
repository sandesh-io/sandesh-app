require "rails_helper"

# WABA-level webhooks: the events that say the connection itself changed, rather
# than that a message moved. They carry no metadata.phone_number_id, so they
# route by the WABA id in entry.id.
RSpec.describe WebhookProcessJob, "account-level events" do
  let(:workspace) { create(:workspace, :live, waba_id: "WABA-1", phone_number_id: "PN123") }
  let!(:owner) { create(:user, workspace:, role: "owner") }

  def account_payload(field:, value:, waba_id: "WABA-1", time: nil)
    entry = { "id" => waba_id, "changes" => [ { "field" => field, "value" => value } ] }
    entry["time"] = time.to_i if time
    { "entry" => [ entry ] }
  end

  def run(payload)
    event = WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload:)
    described_class.perform_now(event.id)
  end

  describe "account_update" do
    it "marks the connection lost when the customer removes Sandesh, keeping their data" do
      run(account_payload(field: "account_update", value: { "event" => "PARTNER_REMOVED" }))

      ws = workspace.reload
      expect(ws.connection_state).to eq("connection_lost")
      # Reconnecting must not cost them contacts, threads or templates — so the
      # credentials stay on the row and only the status moves.
      expect(ws.access_token).to be_present
      expect(ws.connection_error).to match(/disconnected from Sandesh/)
      expect(owner.notifications.last.title).to eq("WhatsApp disconnected")
    end

    it "records Meta's ban reason when the account is disabled" do
      run(account_payload(field: "account_update",
                          value: { "event" => "DISABLED_UPDATE", "ban_info" => { "waba_ban_state" => "SCHEDULE_FOR_DISABLE" } }))

      expect(workspace.reload.connection_error).to include("SCHEDULE_FOR_DISABLE")
    end

    it "clears the alarm when the customer reconnects" do
      workspace.connection_lost!("gone")

      run(account_payload(field: "account_update", value: { "event" => "PARTNER_APP_INSTALLED" }))

      ws = workspace.reload
      expect(ws.connection_state).to eq("connected")
      expect(ws.connection_error).to be_nil
    end

    # entry.id names the account the event is about. Written straight to the
    # workspace, one WABA being disabled at Meta declared the whole tenant
    # disconnected — and the reconnect left that WABA's own row reading "lost".
    describe "an event about a second WABA" do
      let!(:primary) { create(:waba, workspace:, waba_id: "WABA-1", connection_status: "connected") }
      let!(:second) do
        create(:waba, workspace:, waba_id: "WABA-2", primary: false, connection_status: "connected")
      end

      it "flags only that account" do
        run(account_payload(field: "account_update", waba_id: "WABA-2",
                            value: { "event" => "DISABLED_UPDATE",
                                     "ban_info" => { "waba_ban_state" => "DISABLE" } }))

        expect(second.reload.connection_status).to eq("connection_lost")
        expect(second.connection_error).to include("DISABLE")
        expect(primary.reload.connection_status).to eq("connected")
        expect(workspace.reload.connection_state).to eq("connected")
      end

      it "clears only that account's alarm on its reconnect" do
        second.connection_lost!("disabled")
        workspace.connection_lost!("primary died separately")

        run(account_payload(field: "account_update", waba_id: "WABA-2",
                            value: { "event" => "ACCOUNT_RECONNECTED" }))

        expect(second.reload.connection_status).to eq("connected")
        expect(workspace.reload.connection_state).to eq("connection_lost")
      end

      # The primary WABA and the legacy columns are one connection, and the
      # reconnect has to move both — leaving the row at "lost" made the dashboard
      # contradict the columns the moment the asset graph started driving it.
      it "lifts the primary WABA's row with the workspace's" do
        workspace.connection_lost!("gone")

        run(account_payload(field: "account_update", value: { "event" => "PARTNER_ADDED" }))

        expect(workspace.reload.connection_state).to eq("connected")
        expect(primary.reload.connection_status).to eq("connected")
      end
    end

    it "notifies but stays connected on a policy violation — messages still send" do
      run(account_payload(field: "account_update",
                          value: { "event" => "ACCOUNT_VIOLATION", "violation_info" => { "violation_type" => "BUSINESS_POLICY" } }))

      expect(workspace.reload.connection_state).to eq("connected")
      expect(owner.notifications.last.title).to eq("WhatsApp policy violation")
    end

    it "notifies on a messaging restriction" do
      run(account_payload(field: "account_update", value: {
        "event" => "ACCOUNT_RESTRICTION",
        "restriction_info" => [ { "restriction_type" => "RESTRICTED_BIZ_INITIATED_MESSAGING" } ]
      }))

      expect(owner.notifications.last.body).to include("RESTRICTED_BIZ_INITIATED_MESSAGING")
    end

    # Guessing a tenant here would flip the wrong customer's connection off.
    it "drops an event for a WABA no workspace owns" do
      run(account_payload(field: "account_update", value: { "event" => "PARTNER_REMOVED" }, waba_id: "WABA-STRANGER"))

      expect(workspace.reload.connection_state).to eq("connected")
    end
  end

  # Routing moves to the asset graph, with the legacy workspaces column as the
  # fallback for anything connected before it existed. Both fail closed.
  describe "routing by the asset graph" do
    it "resolves the workspace through its WABA row" do
      # A workspace whose legacy column can't be what matched.
      graph_workspace = create(:workspace, :live, waba_id: nil, phone_number_id: "PN999")
      create(:waba, workspace: graph_workspace, waba_id: "WABA-GRAPH")

      run(account_payload(field: "account_update", value: { "event" => "PARTNER_REMOVED" }, waba_id: "WABA-GRAPH"))

      expect(graph_workspace.reload.connection_state).to eq("connection_lost")
      expect(workspace.reload.connection_state).to eq("connected")
    end

    it "mirrors the lost connection onto the WABA row, so the graph never reads healthier than the truth" do
      waba = create(:waba, workspace:, waba_id: "WABA-1")

      run(account_payload(field: "account_update", value: { "event" => "ACCOUNT_DELETED" }))

      expect(waba.reload).to have_attributes(connection_status: "connection_lost", token_verified_at: nil)
      expect(waba.connection_error).to match(/deleted at Meta/)
      # The token stays: reconnecting must not cost the customer their data.
      expect(waba.access_token).to be_present
    end

    it "drops a WABA-level event whose id matches no row in either place" do
      create(:waba, workspace:, waba_id: "WABA-1")

      run(account_payload(field: "account_update", value: { "event" => "PARTNER_REMOVED" }, waba_id: "WABA-UNKNOWN"))

      expect(workspace.reload.connection_state).to eq("connected")
    end
  end

  describe "phone_number_quality_update" do
    # Webhooks send bare digits; the Graph phone-numbers endpoint sends a
    # formatted number. Matching without normalising finds nothing.
    it "records the new tier against the line, matching on digits" do
      line = workspace.default_phone_number
      line.update!(display_phone_number: "+61 400 111 111")

      run(account_payload(field: "phone_number_quality_update", value: {
        "display_phone_number" => "61400111111",
        "event" => "THROUGHPUT_UPGRADE",
        "max_daily_conversations_per_business" => "TIER_10K"
      }))

      expect(line.reload.messaging_tier).to eq("TIER_10K")
    end

    it "falls back to current_limit while Meta still ships it" do
      line = workspace.default_phone_number
      line.update!(display_phone_number: "+61 400 111 111")

      run(account_payload(field: "phone_number_quality_update", value: {
        "display_phone_number" => "61400111111", "current_limit" => "TIER_1K"
      }))

      expect(line.reload.messaging_tier).to eq("TIER_1K")
    end
  end

  # Payload shapes taken from Meta's webhook reference for
  # business_capability_update, verified 2026-08-07.
  describe "business_capability_update" do
    let!(:waba) { create(:waba, workspace:, waba_id: "WABA-1") }

    it "records the portfolio tier and the phone-number allowance on the WABA row" do
      run(account_payload(field: "business_capability_update", value: {
        "max_daily_conversations_per_business" => "TIER_10K",
        "max_phone_numbers_per_waba" => 25
      }))

      expect(waba.reload).to have_attributes(messaging_tier: "TIER_10K", max_phone_numbers: 25)
    end

    # Meta's own reference example ships the raw daily cap as an integer, and
    # the deprecated key is an integer by definition. One column, one vocabulary.
    it "normalises the deprecated integer cap into the TIER_* vocabulary" do
      run(account_payload(field: "business_capability_update", value: {
        "max_daily_conversation_per_phone" => 250,
        "max_phone_numbers_per_business" => 2
      }))

      expect(waba.reload).to have_attributes(messaging_tier: "TIER_250", max_phone_numbers: 2)
    end

    it "treats -1 as unlimited" do
      run(account_payload(field: "business_capability_update",
                          value: { "max_daily_conversation_per_phone" => -1 }))

      expect(waba.reload.messaging_tier).to eq("TIER_UNLIMITED")
    end

    it "ignores a cap it has no tier name for, rather than storing a bare number" do
      run(account_payload(field: "business_capability_update",
                          value: { "max_daily_conversations_per_business" => 7 }))

      expect(waba.reload.messaging_tier).to be_nil
    end

    it "tells the owner when the limit actually moves, and stays quiet on the first sync" do
      run(account_payload(field: "business_capability_update",
                          value: { "max_daily_conversations_per_business" => "TIER_1K" }, time: 1.hour.ago))
      expect(owner.notifications.count).to eq(0)

      run(account_payload(field: "business_capability_update",
                          value: { "max_daily_conversations_per_business" => "TIER_10K" }, time: 1.minute.ago))

      expect(owner.notifications.last).to have_attributes(title: "Messaging limit updated")
      expect(owner.notifications.last.body).to include("TIER_10K")
    end

    it "is idempotent — a redelivery of the same event changes nothing and says nothing" do
      payload = account_payload(field: "business_capability_update",
                                value: { "max_daily_conversations_per_business" => "TIER_2K" }, time: 1.minute.ago)
      run(payload)
      run(payload)

      expect(waba.reload.messaging_tier).to eq("TIER_2K")
      expect(owner.notifications.count).to eq(0)
    end

    # The out-of-order replay: receipts arrive late, and a stale redelivery must
    # not downgrade a live account's tier under it.
    it "refuses an older capability event that arrives after a newer one" do
      run(account_payload(field: "business_capability_update",
                          value: { "max_daily_conversations_per_business" => "TIER_100K" }, time: 5.minutes.ago))
      run(account_payload(field: "business_capability_update",
                          value: { "max_daily_conversations_per_business" => "TIER_250" }, time: 2.hours.ago))

      expect(waba.reload.messaging_tier).to eq("TIER_100K")
    end

    # A downgrade is real news, not an error — the guard is on order, not direction.
    it "applies a genuine downgrade that arrives in order" do
      run(account_payload(field: "business_capability_update",
                          value: { "max_daily_conversations_per_business" => "TIER_100K" }, time: 2.hours.ago))
      run(account_payload(field: "business_capability_update",
                          value: { "max_daily_conversations_per_business" => "TIER_250" }, time: 5.minutes.ago))

      expect(waba.reload.messaging_tier).to eq("TIER_250")
    end

    it "drops the event for a workspace that has no WABA row to hold it" do
      legacy = create(:workspace, :live, waba_id: "WABA-LEGACY", phone_number_id: "PN-LEGACY")

      expect {
        run(account_payload(field: "business_capability_update", waba_id: "WABA-LEGACY",
                            value: { "max_daily_conversations_per_business" => "TIER_10K" }))
      }.not_to raise_error

      expect(legacy.reload.primary_waba).to be_nil
    end
  end

  # Meta's policy review of the WABA. NOT business verification — different axis.
  describe "account_review_update" do
    let!(:waba) { create(:waba, workspace:, waba_id: "WABA-1") }

    it "records the verdict on the WABA row and dual-writes the legacy column" do
      run(account_payload(field: "account_review_update", value: { "decision" => "APPROVED" }))

      expect(waba.reload.account_review_status).to eq("APPROVED")
      expect(workspace.reload.account_review_status).to eq("APPROVED")
    end

    it "notifies the owner on a rejection — they have to act on it" do
      run(account_payload(field: "account_review_update", value: { "decision" => "REJECTED" }))

      expect(owner.notifications.last).to have_attributes(title: "WhatsApp account review")
      expect(owner.notifications.last.body).to include("rejected")
    end

    it "stays quiet on approval" do
      run(account_payload(field: "account_review_update", value: { "decision" => "APPROVED" }))

      expect(owner.notifications.count).to eq(0)
    end

    it "ignores a verdict outside Meta's documented vocabulary" do
      run(account_payload(field: "account_review_update", value: { "decision" => "SOMETHING_NEW" }))

      expect(waba.reload.account_review_status).to be_nil
      expect(workspace.reload.account_review_status).to be_nil
    end

    it "refuses an older verdict that arrives after a newer one" do
      run(account_payload(field: "account_review_update", value: { "decision" => "APPROVED" }, time: 5.minutes.ago))
      run(account_payload(field: "account_review_update", value: { "decision" => "REJECTED" }, time: 2.hours.ago))

      expect(waba.reload.account_review_status).to eq("APPROVED")
      expect(workspace.reload.account_review_status).to eq("APPROVED")
    end

    it "does not re-notify when the same verdict is redelivered" do
      payload = account_payload(field: "account_review_update", value: { "decision" => "REJECTED" }, time: 1.minute.ago)
      run(payload)
      run(payload)

      expect(owner.notifications.count).to eq(1)
    end

    # Pre-graph workspaces still get the legacy column written; there is simply
    # no row to mirror it onto.
    it "still records the verdict for a workspace with no WABA row" do
      legacy = create(:workspace, :live, waba_id: "WABA-LEGACY", phone_number_id: "PN-LEGACY")

      run(account_payload(field: "account_review_update", value: { "decision" => "REJECTED" }, waba_id: "WABA-LEGACY"))

      expect(legacy.reload.account_review_status).to eq("REJECTED")
    end
  end

  describe "phone_number_name_update" do
    it "adopts an approved display name" do
      line = workspace.default_phone_number
      line.update!(display_phone_number: "+61 400 111 111")

      run(account_payload(field: "phone_number_name_update", value: {
        "display_phone_number" => "61400111111", "decision" => "APPROVED", "requested_verified_name" => "Bright Coffee"
      }))

      expect(line.reload).to have_attributes(display_name: "Bright Coffee", name_status: "APPROVED")
    end

    it "records a rejection without renaming the line" do
      line = workspace.default_phone_number
      line.update!(display_phone_number: "+61 400 111 111", display_name: "Bright Coffee")

      run(account_payload(field: "phone_number_name_update", value: {
        "display_phone_number" => "61400111111", "decision" => "REJECTED",
        "requested_verified_name" => "Coffee!!!", "rejection_reason" => "NAME_FORMAT_UNACCEPTABLE"
      }))

      expect(line.reload).to have_attributes(display_name: "Bright Coffee", name_status: "REJECTED")
    end
  end
end
