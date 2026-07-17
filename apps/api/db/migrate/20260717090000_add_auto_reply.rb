class AddAutoReply < ActiveRecord::Migration[8.1]
  def change
    change_table :workspaces, bulk: true do |t|
      t.boolean :auto_reply_enabled, null: false, default: false
      t.text :business_profile # what the bot knows: products, prices, policies
      t.jsonb :auto_reply_rules, null: false, default: [] # [{keywords: [...], reply: "..."}]
    end

    # Distinguish bot replies from human ones — UI badge + analytics
    add_column :messages, :automated, :boolean, null: false, default: false
  end
end
