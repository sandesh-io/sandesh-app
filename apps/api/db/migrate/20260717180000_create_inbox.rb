class CreateInbox < ActiveRecord::Migration[8.1]
  def change
    # One conversation per contact — the shared-inbox unit of work. Carries
    # status, assignment, snooze, and read-tracking so a team can triage.
    create_table :conversations do |t|
      t.references :workspace, null: false, foreign_key: true
      t.references :contact, null: false, foreign_key: true
      t.references :assigned_user, foreign_key: { to_table: :users, on_delete: :nullify }
      t.string :status, null: false, default: "open"
      t.datetime :snooze_until
      t.datetime :last_customer_at  # last inbound — drives sort + reopen
      t.datetime :last_agent_at     # last outbound
      t.datetime :agent_read_at     # everything before this is "read" → unread count
      t.datetime :resolved_at
      t.timestamps
      t.index %i[workspace_id contact_id], unique: true
      t.index %i[workspace_id status]
      t.check_constraint "status IN ('open','pending','snoozed','resolved')", name: "conversations_status_check"
    end

    # Saved / canned replies — typed with a "/shortcut" in the composer.
    create_table :canned_replies do |t|
      t.references :workspace, null: false, foreign_key: true
      t.string :shortcut, null: false   # e.g. "hours" → typed as /hours
      t.string :title, null: false
      t.text :body, null: false
      t.timestamps
      t.index %i[workspace_id shortcut], unique: true
    end

    # Internal notes — teammate-only, never sent to the customer.
    create_table :conversation_notes do |t|
      t.references :conversation, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.text :body, null: false
      t.timestamps
    end
  end
end
