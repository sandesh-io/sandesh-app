class AddWorkspaceCredentials < ActiveRecord::Migration[8.1]
  def change
    change_table :workspaces, bulk: true do |t|
      t.text :access_token # encrypted at the model layer (encrypts :access_token)
      t.string :business_phone_number # human-readable +61…, fetched from Graph on verify
      t.boolean :force_mock, default: false, null: false # pins a workspace to mock even when credentials resolve
      t.datetime :token_verified_at
    end

    # Webhooks route by phone_number_id — two workspaces claiming the same number
    # would misroute inbound messages and opt-outs across tenants.
    add_index :workspaces, :phone_number_id, unique: true, where: "phone_number_id IS NOT NULL"
  end
end
