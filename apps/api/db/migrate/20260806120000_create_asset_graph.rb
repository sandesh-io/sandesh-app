# Phase 1 of the asset graph: makes Meta's real ownership chain
# (Workspace → Business → WABA → Phone) a chain of rows, so a second WABA is an
# insert rather than a redesign.
#
# Step 1 of 3 (see docs/ASSET_GRAPH.md): add the tables and backfill them from
# the existing workspaces columns. Those columns stay authoritative here — no
# reader moves in this migration, so behaviour is unchanged.
class CreateAssetGraph < ActiveRecord::Migration[8.1]
  # Migration-local models: the app classes will keep changing, and a backfill
  # has to keep meaning what it meant the day it ran. `encrypts` is declared
  # here (not inherited) for the same reason — the ciphertext has to be readable
  # by this migration forever, whatever Workspace does later.
  class MigrationWorkspace < ActiveRecord::Base
    self.table_name = "workspaces"
    encrypts :access_token
  end

  class MigrationMetaBusiness < ActiveRecord::Base
    self.table_name = "meta_businesses"
  end

  class MigrationWaba < ActiveRecord::Base
    self.table_name = "wabas"
    encrypts :access_token
  end

  def up
    create_table :meta_businesses do |t|
      t.references :workspace, null: false, foreign_key: true
      t.string   :meta_business_id, null: false        # owner_business_info.id
      t.string   :name
      t.string   :verification_status, null: false, default: "unknown"
      t.datetime :verified_at
      t.timestamps
    end
    add_index :meta_businesses, :meta_business_id, unique: true
    add_check_constraint :meta_businesses,
                         "verification_status IN ('unknown','not_verified','pending','verified','failed')",
                         name: "meta_businesses_verification_status_check"

    create_table :wabas do |t|
      t.references :workspace,     null: false, foreign_key: true
      t.references :meta_business, null: true,  foreign_key: true
      t.string   :waba_id, null: false
      t.string   :name
      t.text     :access_token                         # Waba encrypts :access_token
      t.string   :token_source, null: false, default: "embedded_signup"
      t.string   :meta_system_user_id
      t.string   :account_review_status
      t.string   :connection_status, null: false, default: "not_connected"
      t.text     :connection_error
      t.string   :currency
      t.string   :timezone_id
      t.datetime :connected_at
      t.datetime :token_verified_at
      t.datetime :subscribed_at                        # subscribed_apps succeeded
      t.boolean  :primary, null: false, default: true
      t.timestamps
    end
    add_index :wabas, :waba_id, unique: true
    # One primary WABA per workspace — the row Whatsapp::Credentials falls back
    # to when a line names no WABA of its own. Enforced here, not in the model:
    # two concurrent connects would both pass a validation.
    add_index :wabas, [ :workspace_id ], unique: true, where: "\"primary\"",
              name: "index_wabas_one_primary_per_workspace"
    # Mirrors the workspaces CHECK list verbatim — the two columns describe the
    # same lifecycle and must never drift apart.
    add_check_constraint :wabas,
                         "connection_status IN ('not_connected','connecting','connected','connection_lost','disconnected')",
                         name: "wabas_connection_status_check"
    add_check_constraint :wabas,
                         "token_source IN ('manual','embedded_signup')",
                         name: "wabas_token_source_check"

    # Nullable: mock/demo lines and any workspace that never connected have no
    # WABA to point at, and a line must never be blocked from existing by one.
    add_reference :phone_numbers, :waba, foreign_key: true

    backfill!
  end

  def down
    remove_reference :phone_numbers, :waba, foreign_key: true
    drop_table :wabas
    drop_table :meta_businesses
  end

  private

  # One Waba (+ MetaBusiness when Meta told us one) per workspace that has a
  # WABA id today, and every existing line pointed at it. Idempotent: re-running
  # finds the rows it made last time.
  def backfill!
    [ MigrationWorkspace, MigrationMetaBusiness, MigrationWaba ].each(&:reset_column_information)

    MigrationWorkspace.where.not(waba_id: nil).where.not(waba_id: "").find_each do |workspace|
      # Another workspace already claimed this WABA id (shouldn't happen — the
      # workspaces table has no unique index on it, which is part of why this
      # table exists). First holder wins; never move a WABA between tenants.
      existing = MigrationWaba.find_by(waba_id: workspace.waba_id)
      next if existing && existing.workspace_id != workspace.id

      business = backfill_business(workspace)
      waba = existing || MigrationWaba.new(waba_id: workspace.waba_id, workspace_id: workspace.id)
      waba.assign_attributes(
        meta_business_id: business&.id,
        name: workspace.meta_business_name.presence,
        access_token: workspace.access_token.presence,
        token_source: workspace.token_source,
        meta_system_user_id: workspace.meta_system_user_id.presence,
        account_review_status: workspace.account_review_status.presence,
        connection_status: workspace.connection_status,
        connection_error: workspace.connection_error.presence,
        connected_at: workspace.connected_at,
        token_verified_at: workspace.token_verified_at,
        # Not a guess: Meta::EmbeddedSignup only persists after the
        # subscribed_apps call succeeds, so an embedded-signup connection is
        # subscribed as of the moment it connected. Manual setups never
        # subscribed through us.
        subscribed_at: (workspace.connected_at if workspace.token_source == "embedded_signup"),
        primary: true
      )
      waba.save!

      execute(<<~SQL.squish)
        UPDATE phone_numbers SET waba_id = #{waba.id}, updated_at = NOW()
        WHERE workspace_id = #{workspace.id} AND waba_id IS NULL
      SQL
    end
  end

  def backfill_business(workspace)
    meta_id = workspace.meta_business_id.presence or return nil

    business = MigrationMetaBusiness.find_by(meta_business_id: meta_id)
    # Owned by a different tenant (an agency's businesses can legitimately sit
    # behind two workspaces). Leave the WABA's business unset rather than hand
    # one workspace a row that belongs to another.
    return nil if business && business.workspace_id != workspace.id

    business || MigrationMetaBusiness.create!(
      workspace_id: workspace.id,
      meta_business_id: meta_id,
      name: workspace.meta_business_name.presence,
      verification_status: "unknown"
    )
  end
end
