# Core Sandesh domain. Invariants live in the database, not just the app:
# CHECK constraints for enums, NOT NULL everywhere it matters, FKs with
# explicit on_delete, unique indexes for idempotency.
class CreateCoreSchema < ActiveRecord::Migration[8.1]
  def change
    create_table :workspaces do |t|
      t.string :name, null: false
      t.string :waba_id
      t.string :phone_number_id
      t.string :mode, null: false, default: "mock"
      t.string :quality_rating, null: false, default: "GREEN"
      t.timestamps
      t.check_constraint "mode IN ('mock','live')", name: "workspaces_mode_check"
      t.check_constraint "quality_rating IN ('GREEN','YELLOW','RED')", name: "workspaces_quality_check"
    end

    create_table :contacts do |t|
      t.references :workspace, null: false, foreign_key: true
      t.string :name, null: false
      t.string :wa_id, null: false # E.164 digits, no '+' — Cloud API `to` format
      t.string :tags, array: true, null: false, default: []
      t.string :opt_in_status, null: false, default: "unknown"
      t.datetime :opted_in_at
      t.string :opt_in_source # where consent was captured — required evidence under AU Spam Act / UK PECR
      t.datetime :last_inbound_at # drives the 24-hour customer-service window
      t.timestamps
      t.index %i[workspace_id wa_id], unique: true
      t.index :tags, using: :gin
      t.check_constraint "opt_in_status IN ('opted_in','opted_out','unknown')", name: "contacts_opt_in_check"
      t.check_constraint "wa_id ~ '^[0-9]{8,15}$'", name: "contacts_wa_id_format_check"
    end

    create_table :message_templates do |t|
      t.references :workspace, null: false, foreign_key: true
      t.string :name, null: false # lowercase_snake, Meta's format
      t.string :language, null: false, default: "en"
      t.string :category, null: false
      t.string :status, null: false, default: "draft"
      t.text :body, null: false
      t.jsonb :variables, null: false, default: [] # labels for {{1}}, {{2}}, …
      t.string :meta_template_id # id assigned by Meta after submission
      t.text :rejected_reason
      t.timestamps
      t.index %i[workspace_id name language], unique: true
      t.check_constraint "category IN ('MARKETING','UTILITY','AUTHENTICATION')", name: "templates_category_check"
      t.check_constraint "status IN ('draft','pending','approved','rejected','paused')", name: "templates_status_check"
    end

    create_table :campaigns do |t|
      t.references :workspace, null: false, foreign_key: true
      t.references :message_template, null: false, foreign_key: true
      t.string :name, null: false
      t.string :audience_tag # null = all opted-in
      t.jsonb :variable_values, null: false, default: []
      t.string :status, null: false, default: "draft"
      t.datetime :started_at
      t.datetime :completed_at
      # Denormalized counters, updated atomically (update_counters) from jobs/webhooks.
      t.integer :total_count, null: false, default: 0
      t.integer :sent_count, null: false, default: 0
      t.integer :delivered_count, null: false, default: 0
      t.integer :read_count, null: false, default: 0
      t.integer :failed_count, null: false, default: 0
      t.integer :replied_count, null: false, default: 0
      t.timestamps
      t.check_constraint "status IN ('draft','sending','completed','failed')", name: "campaigns_status_check"
    end

    create_table :messages do |t|
      t.references :workspace, null: false, foreign_key: true
      t.references :campaign, foreign_key: true # null = conversational
      t.references :contact, null: false, foreign_key: true
      t.string :direction, null: false
      t.text :body, null: false
      t.string :status, null: false, default: "queued"
      t.string :wa_message_id # wamid from Cloud API — dedupe/receipt key
      t.text :error_message
      t.timestamps
      t.index :wa_message_id, unique: true, where: "wa_message_id IS NOT NULL"
      t.index %i[contact_id created_at]
      t.index %i[campaign_id status]
      t.check_constraint "direction IN ('outbound','inbound')", name: "messages_direction_check"
      t.check_constraint "status IN ('queued','sent','delivered','read','failed')", name: "messages_status_check"
    end

    # Raw Meta webhook deliveries — processed asynchronously, deduped by event key.
    create_table :webhook_events do |t|
      t.string :dedupe_key, null: false
      t.jsonb :payload, null: false
      t.datetime :processed_at
      t.text :processing_error
      t.timestamps
      t.index :dedupe_key, unique: true
    end
  end
end
