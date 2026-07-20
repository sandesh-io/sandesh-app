# Per-user in-app notifications. Fired by real events (campaign finished, a
# teammate joining). No external channel — this is the in-app bell only.
class CreateNotifications < ActiveRecord::Migration[8.1]
  def change
    create_table :notifications do |t|
      t.references :user, null: false, foreign_key: true
      t.references :workspace, null: false, foreign_key: true
      t.string :kind, null: false
      t.string :title, null: false
      t.text :body
      t.string :link
      t.datetime :read_at
      t.timestamps

      t.index %i[user_id created_at]
      t.index %i[user_id read_at]
      t.check_constraint "kind IN ('campaign_completed','member_joined','inbound_message','system')", name: "notifications_kind_check"
    end
  end
end
