class CreateConsentEvents < ActiveRecord::Migration[8.1]
  # Append-only consent audit log. Every opt-in / opt-out transition lands here
  # with its source + timestamp — the legal evidence trail under the AU Spam Act
  # 2003 and UK PECR. Written from ONE place (Contact#log_consent_change), so
  # manual, CSV import, bulk action, and STOP-reply paths are all captured.
  def change
    create_table :consent_events do |t|
      t.references :contact, null: false, foreign_key: true      # already indexed
      t.references :workspace, null: false, foreign_key: true    # already indexed
      t.string :event, null: false                                # opted_in | opted_out
      t.string :source                                            # who/when/how — evidence
      t.datetime :created_at, null: false
      t.check_constraint "event IN ('opted_in','opted_out')", name: "consent_events_event_check"
    end

    # Backfill from current state so existing contacts have a timeline, not a blank.
    up_only do
      execute <<~SQL.squish
        INSERT INTO consent_events (contact_id, workspace_id, event, source, created_at)
        SELECT id, workspace_id, 'opted_in', opt_in_source, COALESCE(opted_in_at, created_at)
        FROM contacts WHERE opt_in_status = 'opted_in'
      SQL
      execute <<~SQL.squish
        INSERT INTO consent_events (contact_id, workspace_id, event, source, created_at)
        SELECT id, workspace_id, 'opted_out', NULL, updated_at
        FROM contacts WHERE opt_in_status = 'opted_out'
      SQL
    end
  end
end
