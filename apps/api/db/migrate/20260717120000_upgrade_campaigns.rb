class UpgradeCampaigns < ActiveRecord::Migration[8.1]
  def change
    change_table :campaigns, bulk: true do |t|
      # Multi-tag segmentation + exclusions (audience_tag kept for back-compat)
      t.string :audience_tags, array: true, null: false, default: []
      t.string :exclude_tags, array: true, null: false, default: []

      # Scheduling — null = send now
      t.datetime :scheduled_at
      t.datetime :canceled_at
      t.datetime :paused_at

      # Cost snapshot at send time (integer minor units — USD cents; see finance rules)
      t.integer :estimated_cost_cents, null: false, default: 0
      t.string :template_category # snapshot for pricing/analytics even if template changes
    end

    add_index :campaigns, %i[workspace_id scheduled_at], where: "scheduled_at IS NOT NULL"

    # Add 'scheduled', 'paused', 'canceled' to the status CHECK
    remove_check_constraint :campaigns, name: "campaigns_status_check"
    add_check_constraint :campaigns,
                         "status IN ('draft','scheduled','sending','paused','completed','failed','canceled')",
                         name: "campaigns_status_check"

    # Per-message pricing deck — effective-dated, server-side source of truth.
    # price_micros = USD millionths per delivered message (sub-cent precision).
    create_table :message_rates do |t|
      t.string :category, null: false      # MARKETING / UTILITY / AUTHENTICATION
      t.string :market, null: false         # ISO-ish bucket: AU, GB, NP, DEFAULT
      t.integer :price_micros, null: false
      t.date :effective_from, null: false, default: "2026-01-01"
      t.timestamps
      t.index %i[category market effective_from], unique: true, name: "idx_message_rates_lookup"
      t.check_constraint "price_micros >= 0", name: "message_rates_price_check"
      t.check_constraint "category IN ('MARKETING','UTILITY','AUTHENTICATION')", name: "message_rates_category_check"
    end
  end
end
