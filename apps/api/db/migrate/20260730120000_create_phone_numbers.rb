# Models Meta's actual scoping: the customer-service window and quality rating
# live on the (business phone number, customer) pair, not on the workspace. The
# product stays single-number for now — every workspace gets exactly one default
# row mirroring its legacy columns — but conversations and messages key on the
# number from day one, so multi-number later is additive instead of a re-key of
# live data.
class CreatePhoneNumbers < ActiveRecord::Migration[8.1]
  # Pre-production migration: no live traffic exists, both tables are small, so
  # the backfill + NOT NULL + index swap run in one transaction. Once prod
  # exists, a change of this shape must be the online-safe expand → backfill in
  # batches → NOT VALID CHECK → contract sequence instead.
  def up
    create_table :phone_numbers do |t|
      t.references :workspace, null: false, foreign_key: true
      t.string :meta_phone_number_id
      t.string :display_phone_number
      t.timestamps
    end
    # Webhook routing key. Partial: mock workspaces have no Meta number yet.
    add_index :phone_numbers, :meta_phone_number_id, unique: true,
              where: "meta_phone_number_id IS NOT NULL"

    # One default row per workspace, mirroring the legacy credential columns
    # (which stay the source of truth — see Workspace#sync_default_phone_number).
    execute <<~SQL
      INSERT INTO phone_numbers (workspace_id, meta_phone_number_id, display_phone_number, created_at, updated_at)
      SELECT id, phone_number_id, business_phone_number, NOW(), NOW() FROM workspaces
    SQL

    # The unique (phone_number_id, contact_id) index below serves prefix lookups,
    # so no separate index on conversations.phone_number_id.
    add_reference :conversations, :phone_number, foreign_key: true, index: false
    add_reference :messages, :phone_number, foreign_key: true

    execute <<~SQL
      UPDATE conversations SET phone_number_id = phone_numbers.id
      FROM phone_numbers WHERE phone_numbers.workspace_id = conversations.workspace_id
    SQL
    execute <<~SQL
      UPDATE messages SET phone_number_id = phone_numbers.id
      FROM phone_numbers WHERE phone_numbers.workspace_id = messages.workspace_id
    SQL

    change_column_null :conversations, :phone_number_id, false
    change_column_null :messages, :phone_number_id, false

    # Per-conversation 24h-window anchor (advanced forward-only from Meta's
    # inbound timestamp, exactly like contacts.last_inbound_at). Distinct from
    # last_customer_at, which is a server-clock activity timestamp and misses
    # reactions.
    add_column :conversations, :last_inbound_at, :datetime
    execute <<~SQL
      UPDATE conversations SET last_inbound_at = contacts.last_inbound_at
      FROM contacts WHERE contacts.id = conversations.contact_id
    SQL

    # The re-key: one thread per (line, customer) — Meta's real conversation unit.
    add_index :conversations, [ :phone_number_id, :contact_id ], unique: true
    remove_index :conversations, name: "index_conversations_on_workspace_id_and_contact_id"
  end

  # Assumes single-number data (true until multi-number ships): if a workspace
  # ever holds two lines with threads to the same contact, re-adding the old
  # unique index will refuse — resolve those rows by hand before rolling back.
  def down
    add_index :conversations, [ :workspace_id, :contact_id ], unique: true,
              name: "index_conversations_on_workspace_id_and_contact_id"
    remove_index :conversations, [ :phone_number_id, :contact_id ]
    remove_column :conversations, :last_inbound_at
    remove_reference :messages, :phone_number, foreign_key: true
    remove_reference :conversations, :phone_number, foreign_key: true
    drop_table :phone_numbers
  end
end
