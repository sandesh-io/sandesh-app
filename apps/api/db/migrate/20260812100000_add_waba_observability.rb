class AddWabaObservability < ActiveRecord::Migration[8.1]
  def change
    # Append-only history of every WABA connection state change. A current
    # value cannot answer the question that actually gets asked in production:
    # a workspace that flapped connected → connection_lost → connected
    # overnight looks perfectly healthy at 9am, which is exactly when someone
    # asks why last night's campaign failed.
    create_table :connection_events do |t|
      t.references :waba, null: false, foreign_key: true
      # Denormalised so "which tenant is broken" is answerable without a join,
      # and so the row survives as history if the WABA link is ever nullified.
      t.references :workspace, null: false, foreign_key: true
      # Null on the very first transition: there was no previous state.
      t.string :from_status
      t.string :to_status, null: false
      t.text :reason
      t.datetime :created_at, null: false
    end
    add_index :connection_events, [ :waba_id, :created_at ]

    statuses = Workspace::CONNECTION_STATUSES.map { |s| "'#{s}'" }.join(", ")
    add_check_constraint :connection_events,
                         "to_status IN (#{statuses})",
                         name: "connection_events_to_status_check"
    add_check_constraint :connection_events,
                         "from_status IS NULL OR from_status IN (#{statuses})",
                         name: "connection_events_from_status_check"

    # Webhook lag is the one signal that cannot be reconstructed later: once the
    # row is written, the gap between Meta's own clock and ours is gone. Both
    # columns are stamped by WebhookProcessJob rather than at ingest — the
    # controller's job is to return 200 fast (Meta retries non-200s
    # aggressively), and neither value is knowable without parsing the payload.
    add_reference :webhook_events, :waba, foreign_key: true, null: true
    # Meta's timestamp for the newest thing this payload reports. Nullable
    # because not every payload carries one, and a guessed anchor is worse than
    # no measurement.
    add_column :webhook_events, :event_at, :datetime
  end
end
