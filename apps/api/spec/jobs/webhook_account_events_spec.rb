require "rails_helper"

# WABA-level webhooks: the events that say the connection itself changed, rather
# than that a message moved. They carry no metadata.phone_number_id, so they
# route by the WABA id in entry.id.
RSpec.describe WebhookProcessJob, "account-level events" do
  let(:workspace) { create(:workspace, :live, waba_id: "WABA-1", phone_number_id: "PN123") }
  let!(:owner) { create(:user, workspace:, role: "owner") }

  def account_payload(field:, value:, waba_id: "WABA-1")
    { "entry" => [ { "id" => waba_id, "changes" => [ { "field" => field, "value" => value } ] } ] }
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
