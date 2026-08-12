# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_08_12_100000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "admin_audit_logs", force: :cascade do |t|
    t.string "action", null: false
    t.bigint "admin_user_id", null: false
    t.datetime "created_at", null: false
    t.string "ip"
    t.jsonb "metadata", default: {}, null: false
    t.bigint "target_id"
    t.string "target_type"
    t.index ["admin_user_id", "created_at"], name: "index_admin_audit_logs_on_admin_user_id_and_created_at"
    t.index ["target_type", "target_id"], name: "index_admin_audit_logs_on_target_type_and_target_id"
  end

  create_table "admin_users", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "email", null: false
    t.string "name", null: false
    t.string "password_digest", null: false
    t.string "role", default: "super_admin", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_admin_users_on_email", unique: true
    t.check_constraint "email::text = lower(email::text)", name: "admin_users_email_lower_check"
    t.check_constraint "role::text = ANY (ARRAY['super_admin'::character varying, 'staff'::character varying]::text[])", name: "admin_users_role_check"
  end

  create_table "campaigns", force: :cascade do |t|
    t.string "audience_tag"
    t.string "audience_tags", default: [], null: false, array: true
    t.datetime "canceled_at"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.integer "delivered_count", default: 0, null: false
    t.integer "estimated_cost_cents", default: 0, null: false
    t.string "exclude_tags", default: [], null: false, array: true
    t.integer "failed_count", default: 0, null: false
    t.bigint "message_template_id", null: false
    t.string "name", null: false
    t.datetime "paused_at"
    t.bigint "phone_number_id"
    t.integer "read_count", default: 0, null: false
    t.integer "replied_count", default: 0, null: false
    t.datetime "scheduled_at"
    t.integer "sent_count", default: 0, null: false
    t.datetime "started_at"
    t.string "status", default: "draft", null: false
    t.string "template_category"
    t.integer "total_count", default: 0, null: false
    t.datetime "updated_at", null: false
    t.jsonb "variable_values", default: [], null: false
    t.bigint "workspace_id", null: false
    t.index ["message_template_id"], name: "index_campaigns_on_message_template_id"
    t.index ["phone_number_id"], name: "index_campaigns_on_phone_number_id"
    t.index ["workspace_id", "scheduled_at"], name: "index_campaigns_on_workspace_id_and_scheduled_at", where: "(scheduled_at IS NOT NULL)"
    t.index ["workspace_id"], name: "index_campaigns_on_workspace_id"
    t.check_constraint "status::text = ANY (ARRAY['draft'::character varying::text, 'scheduled'::character varying::text, 'sending'::character varying::text, 'paused'::character varying::text, 'completed'::character varying::text, 'failed'::character varying::text, 'canceled'::character varying::text])", name: "campaigns_status_check"
  end

  create_table "canned_replies", force: :cascade do |t|
    t.text "body", null: false
    t.datetime "created_at", null: false
    t.string "shortcut", null: false
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.bigint "workspace_id", null: false
    t.index ["workspace_id", "shortcut"], name: "index_canned_replies_on_workspace_id_and_shortcut", unique: true
    t.index ["workspace_id"], name: "index_canned_replies_on_workspace_id"
  end

  create_table "connection_events", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "from_status"
    t.text "reason"
    t.string "to_status", null: false
    t.bigint "waba_id", null: false
    t.bigint "workspace_id", null: false
    t.index ["waba_id", "created_at"], name: "index_connection_events_on_waba_id_and_created_at"
    t.index ["waba_id"], name: "index_connection_events_on_waba_id"
    t.index ["workspace_id"], name: "index_connection_events_on_workspace_id"
    t.check_constraint "from_status IS NULL OR (from_status::text = ANY (ARRAY['not_connected'::character varying, 'connecting'::character varying, 'connected'::character varying, 'connection_lost'::character varying, 'disconnected'::character varying]::text[]))", name: "connection_events_from_status_check"
    t.check_constraint "to_status::text = ANY (ARRAY['not_connected'::character varying, 'connecting'::character varying, 'connected'::character varying, 'connection_lost'::character varying, 'disconnected'::character varying]::text[])", name: "connection_events_to_status_check"
  end

  create_table "consent_events", force: :cascade do |t|
    t.bigint "contact_id", null: false
    t.datetime "created_at", null: false
    t.string "event", null: false
    t.string "source"
    t.bigint "workspace_id", null: false
    t.index ["contact_id"], name: "index_consent_events_on_contact_id"
    t.index ["workspace_id"], name: "index_consent_events_on_workspace_id"
    t.check_constraint "event::text = ANY (ARRAY['opted_in'::character varying::text, 'opted_out'::character varying::text])", name: "consent_events_event_check"
  end

  create_table "contacts", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "last_inbound_at"
    t.string "name", null: false
    t.string "opt_in_source"
    t.string "opt_in_status", default: "unknown", null: false
    t.datetime "opted_in_at"
    t.string "tags", default: [], null: false, array: true
    t.datetime "updated_at", null: false
    t.string "wa_id", null: false
    t.bigint "workspace_id", null: false
    t.index ["tags"], name: "index_contacts_on_tags", using: :gin
    t.index ["workspace_id", "wa_id"], name: "index_contacts_on_workspace_id_and_wa_id", unique: true
    t.index ["workspace_id"], name: "index_contacts_on_workspace_id"
    t.check_constraint "opt_in_status::text = ANY (ARRAY['opted_in'::character varying::text, 'opted_out'::character varying::text, 'unknown'::character varying::text])", name: "contacts_opt_in_check"
    t.check_constraint "wa_id::text ~ '^[0-9]{8,15}$'::text", name: "contacts_wa_id_format_check"
  end

  create_table "conversation_notes", force: :cascade do |t|
    t.text "body", null: false
    t.bigint "conversation_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["conversation_id"], name: "index_conversation_notes_on_conversation_id"
    t.index ["user_id"], name: "index_conversation_notes_on_user_id"
  end

  create_table "conversations", force: :cascade do |t|
    t.datetime "agent_read_at"
    t.bigint "assigned_user_id"
    t.bigint "contact_id", null: false
    t.datetime "created_at", null: false
    t.datetime "last_agent_at"
    t.datetime "last_customer_at"
    t.datetime "last_inbound_at"
    t.bigint "phone_number_id", null: false
    t.datetime "resolved_at"
    t.datetime "snooze_until"
    t.string "status", default: "open", null: false
    t.datetime "updated_at", null: false
    t.bigint "workspace_id", null: false
    t.index ["assigned_user_id"], name: "index_conversations_on_assigned_user_id"
    t.index ["contact_id"], name: "index_conversations_on_contact_id"
    t.index ["phone_number_id", "contact_id"], name: "index_conversations_on_phone_number_id_and_contact_id", unique: true
    t.index ["workspace_id", "status"], name: "index_conversations_on_workspace_id_and_status"
    t.index ["workspace_id"], name: "index_conversations_on_workspace_id"
    t.check_constraint "status::text = ANY (ARRAY['open'::character varying::text, 'pending'::character varying::text, 'snoozed'::character varying::text, 'resolved'::character varying::text])", name: "conversations_status_check"
  end

  create_table "good_job_batches", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.integer "callback_priority"
    t.text "callback_queue_name"
    t.datetime "created_at", null: false
    t.text "description"
    t.datetime "discarded_at"
    t.datetime "enqueued_at"
    t.datetime "finished_at"
    t.datetime "jobs_finished_at"
    t.text "on_discard"
    t.text "on_finish"
    t.text "on_success"
    t.jsonb "serialized_properties"
    t.datetime "updated_at", null: false
  end

  create_table "good_job_executions", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "active_job_id", null: false
    t.datetime "created_at", null: false
    t.interval "duration"
    t.text "error"
    t.text "error_backtrace", array: true
    t.integer "error_event", limit: 2
    t.datetime "finished_at"
    t.text "job_class"
    t.uuid "process_id"
    t.text "queue_name"
    t.datetime "scheduled_at"
    t.jsonb "serialized_params"
    t.datetime "updated_at", null: false
    t.index ["active_job_id", "created_at"], name: "index_good_job_executions_on_active_job_id_and_created_at"
    t.index ["process_id", "created_at"], name: "index_good_job_executions_on_process_id_and_created_at"
  end

  create_table "good_job_processes", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "lock_type", limit: 2
    t.jsonb "state"
    t.datetime "updated_at", null: false
  end

  create_table "good_job_settings", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "key"
    t.datetime "updated_at", null: false
    t.jsonb "value"
    t.index ["key"], name: "index_good_job_settings_on_key", unique: true
  end

  create_table "good_jobs", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "active_job_id"
    t.uuid "batch_callback_id"
    t.uuid "batch_id"
    t.text "concurrency_key"
    t.datetime "created_at", null: false
    t.datetime "cron_at"
    t.text "cron_key"
    t.text "error"
    t.integer "error_event", limit: 2
    t.integer "executions_count"
    t.datetime "finished_at"
    t.boolean "is_discrete"
    t.text "job_class"
    t.text "labels", array: true
    t.integer "lock_type", limit: 2
    t.datetime "locked_at"
    t.uuid "locked_by_id"
    t.datetime "performed_at"
    t.integer "priority"
    t.text "queue_name"
    t.uuid "retried_good_job_id"
    t.datetime "scheduled_at"
    t.jsonb "serialized_params"
    t.datetime "updated_at", null: false
    t.index ["active_job_id", "created_at"], name: "index_good_jobs_on_active_job_id_and_created_at"
    t.index ["batch_callback_id"], name: "index_good_jobs_on_batch_callback_id", where: "(batch_callback_id IS NOT NULL)"
    t.index ["batch_id"], name: "index_good_jobs_on_batch_id", where: "(batch_id IS NOT NULL)"
    t.index ["concurrency_key", "created_at"], name: "index_good_jobs_on_concurrency_key_and_created_at"
    t.index ["concurrency_key"], name: "index_good_jobs_on_concurrency_key_when_unfinished", where: "(finished_at IS NULL)"
    t.index ["created_at"], name: "index_good_jobs_on_created_at"
    t.index ["cron_key", "created_at"], name: "index_good_jobs_on_cron_key_and_created_at_cond", where: "(cron_key IS NOT NULL)"
    t.index ["cron_key", "cron_at"], name: "index_good_jobs_on_cron_key_and_cron_at_cond", unique: true, where: "(cron_key IS NOT NULL)"
    t.index ["finished_at"], name: "index_good_jobs_jobs_on_finished_at_only", where: "(finished_at IS NOT NULL)"
    t.index ["finished_at"], name: "index_good_jobs_on_discarded", order: :desc, where: "((finished_at IS NOT NULL) AND (error IS NOT NULL))"
    t.index ["id"], name: "index_good_jobs_on_unfinished_or_errored", where: "((finished_at IS NULL) OR (error IS NOT NULL))"
    t.index ["job_class"], name: "index_good_jobs_on_job_class"
    t.index ["labels"], name: "index_good_jobs_on_labels", where: "(labels IS NOT NULL)", using: :gin
    t.index ["locked_by_id"], name: "index_good_jobs_on_locked_by_id", where: "(locked_by_id IS NOT NULL)"
    t.index ["priority", "created_at"], name: "index_good_job_jobs_for_candidate_lookup", where: "(finished_at IS NULL)"
    t.index ["priority", "created_at"], name: "index_good_jobs_jobs_on_priority_created_at_when_unfinished", order: { priority: "DESC NULLS LAST" }, where: "(finished_at IS NULL)"
    t.index ["priority", "scheduled_at", "id"], name: "index_good_jobs_for_candidate_dequeue_unlocked", where: "((finished_at IS NULL) AND (locked_by_id IS NULL))"
    t.index ["priority", "scheduled_at", "id"], name: "index_good_jobs_on_priority_scheduled_at_unfinished", where: "(finished_at IS NULL)"
    t.index ["priority", "scheduled_at"], name: "index_good_jobs_on_priority_scheduled_at_unfinished_unlocked", where: "((finished_at IS NULL) AND (locked_by_id IS NULL))"
    t.index ["queue_name", "scheduled_at", "id"], name: "index_good_jobs_on_queue_name_priority_scheduled_at_unfinished", where: "(finished_at IS NULL)"
    t.index ["queue_name", "scheduled_at"], name: "index_good_jobs_on_queue_name_and_scheduled_at", where: "(finished_at IS NULL)"
    t.index ["queue_name"], name: "index_good_jobs_on_queue_name"
    t.index ["scheduled_at", "queue_name"], name: "index_good_jobs_on_scheduled_at_and_queue_name"
    t.index ["scheduled_at"], name: "index_good_jobs_on_scheduled_at", where: "(finished_at IS NULL)"
  end

  create_table "invitations", force: :cascade do |t|
    t.datetime "accepted_at"
    t.datetime "created_at", null: false
    t.string "email", null: false
    t.datetime "expires_at", null: false
    t.bigint "invited_by_id"
    t.datetime "last_emailed_at"
    t.string "role", default: "member", null: false
    t.string "status", default: "pending", null: false
    t.string "token", null: false
    t.datetime "updated_at", null: false
    t.bigint "workspace_id", null: false
    t.index ["invited_by_id"], name: "index_invitations_on_invited_by_id"
    t.index ["token"], name: "index_invitations_on_token", unique: true
    t.index ["workspace_id", "email"], name: "index_invitations_one_pending_per_email", unique: true, where: "((status)::text = 'pending'::text)"
    t.index ["workspace_id"], name: "index_invitations_on_workspace_id"
    t.check_constraint "email::text = lower(email::text)", name: "invitations_email_lower_check"
    t.check_constraint "role::text = ANY (ARRAY['owner'::character varying::text, 'member'::character varying::text])", name: "invitations_role_check"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying::text, 'accepted'::character varying::text, 'revoked'::character varying::text])", name: "invitations_status_check"
  end

  create_table "message_rates", force: :cascade do |t|
    t.string "category", null: false
    t.datetime "created_at", null: false
    t.date "effective_from", default: "2026-01-01", null: false
    t.string "market", null: false
    t.integer "price_micros", null: false
    t.datetime "updated_at", null: false
    t.index ["category", "market", "effective_from"], name: "idx_message_rates_lookup", unique: true
    t.check_constraint "category::text = ANY (ARRAY['MARKETING'::character varying::text, 'UTILITY'::character varying::text, 'AUTHENTICATION'::character varying::text])", name: "message_rates_category_check"
    t.check_constraint "price_micros >= 0", name: "message_rates_price_check"
  end

  create_table "message_reactions", force: :cascade do |t|
    t.string "actor", null: false
    t.datetime "created_at", null: false
    t.string "emoji", null: false
    t.bigint "message_id", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.string "wa_message_id"
    t.bigint "workspace_id", null: false
    t.index ["message_id", "actor"], name: "index_message_reactions_one_per_actor", unique: true
    t.index ["message_id"], name: "index_message_reactions_on_message_id"
    t.index ["user_id"], name: "index_message_reactions_on_user_id"
    t.index ["wa_message_id"], name: "index_message_reactions_on_wa_message_id", unique: true, where: "(wa_message_id IS NOT NULL)"
    t.index ["workspace_id"], name: "index_message_reactions_on_workspace_id"
    t.check_constraint "(actor::text = 'agent'::text) = (user_id IS NOT NULL)", name: "message_reactions_actor_user_check"
    t.check_constraint "actor::text = ANY (ARRAY['agent'::character varying, 'contact'::character varying]::text[])", name: "message_reactions_actor_check"
  end

  create_table "message_templates", force: :cascade do |t|
    t.datetime "blocked_at"
    t.string "blocked_reason"
    t.text "body", null: false
    t.jsonb "buttons", default: [], null: false
    t.string "category", null: false
    t.datetime "category_updated_at"
    t.datetime "created_at", null: false
    t.string "footer_text"
    t.string "header_text"
    t.string "header_type", default: "none", null: false
    t.string "language", default: "en", null: false
    t.string "meta_template_id"
    t.string "name", null: false
    t.string "pending_category"
    t.datetime "pending_category_at"
    t.string "quality_rating", default: "UNKNOWN", null: false
    t.datetime "quality_updated_at"
    t.text "rejected_reason"
    t.jsonb "sample_values", default: [], null: false
    t.string "status", default: "draft", null: false
    t.datetime "updated_at", null: false
    t.jsonb "variables", default: [], null: false
    t.bigint "workspace_id", null: false
    t.index ["workspace_id", "name", "language"], name: "index_message_templates_on_workspace_id_and_name_and_language", unique: true
    t.index ["workspace_id"], name: "index_message_templates_on_workspace_id"
    t.check_constraint "blocked_at IS NULL OR blocked_reason IS NOT NULL", name: "templates_blocked_reason_check"
    t.check_constraint "category::text = ANY (ARRAY['MARKETING'::character varying::text, 'UTILITY'::character varying::text, 'AUTHENTICATION'::character varying::text])", name: "templates_category_check"
    t.check_constraint "header_type::text = ANY (ARRAY['none'::character varying::text, 'text'::character varying::text, 'image'::character varying::text, 'video'::character varying::text, 'document'::character varying::text])", name: "templates_header_type_check"
    t.check_constraint "status::text = ANY (ARRAY['draft'::character varying::text, 'pending'::character varying::text, 'approved'::character varying::text, 'rejected'::character varying::text, 'paused'::character varying::text])", name: "templates_status_check"
  end

  create_table "messages", force: :cascade do |t|
    t.boolean "automated", default: false, null: false
    t.text "body", null: false
    t.bigint "campaign_id"
    t.bigint "contact_id", null: false
    t.string "context_wa_message_id"
    t.datetime "created_at", null: false
    t.string "direction", null: false
    t.text "error_message"
    t.bigint "phone_number_id", null: false
    t.string "status", default: "queued", null: false
    t.datetime "updated_at", null: false
    t.string "wa_message_id"
    t.bigint "workspace_id", null: false
    t.index ["campaign_id", "contact_id"], name: "index_messages_on_campaign_id_and_contact_id", unique: true, where: "(campaign_id IS NOT NULL)"
    t.index ["campaign_id", "status"], name: "index_messages_on_campaign_id_and_status"
    t.index ["campaign_id"], name: "index_messages_on_campaign_id"
    t.index ["contact_id", "created_at"], name: "index_messages_on_contact_id_and_created_at"
    t.index ["contact_id"], name: "index_messages_on_contact_id"
    t.index ["context_wa_message_id"], name: "index_messages_on_context_wa_message_id", where: "(context_wa_message_id IS NOT NULL)"
    t.index ["phone_number_id"], name: "index_messages_on_phone_number_id"
    t.index ["wa_message_id"], name: "index_messages_on_wa_message_id", unique: true, where: "(wa_message_id IS NOT NULL)"
    t.index ["workspace_id"], name: "index_messages_on_workspace_id"
    t.check_constraint "direction::text = ANY (ARRAY['outbound'::character varying::text, 'inbound'::character varying::text])", name: "messages_direction_check"
    t.check_constraint "status::text = ANY (ARRAY['queued'::character varying::text, 'sent'::character varying::text, 'delivered'::character varying::text, 'read'::character varying::text, 'failed'::character varying::text])", name: "messages_status_check"
  end

  create_table "meta_businesses", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "meta_business_id", null: false
    t.string "name"
    t.datetime "updated_at", null: false
    t.string "verification_status", default: "unknown", null: false
    t.datetime "verified_at"
    t.bigint "workspace_id", null: false
    t.index ["meta_business_id"], name: "index_meta_businesses_on_meta_business_id", unique: true
    t.index ["workspace_id"], name: "index_meta_businesses_on_workspace_id"
    t.check_constraint "verification_status::text = ANY (ARRAY['unknown'::character varying, 'expired'::character varying, 'failed'::character varying, 'ineligible'::character varying, 'not_verified'::character varying, 'pending'::character varying, 'pending_need_more_info'::character varying, 'pending_submission'::character varying, 'rejected'::character varying, 'revoked'::character varying, 'verified'::character varying]::text[])", name: "meta_businesses_verification_status_check"
  end

  create_table "meta_user_requests", force: :cascade do |t|
    t.datetime "completed_at"
    t.string "confirmation_code"
    t.datetime "created_at", null: false
    t.string "kind", null: false
    t.string "meta_user_id", null: false
    t.jsonb "payload", default: {}, null: false
    t.string "status", default: "received", null: false
    t.datetime "updated_at", null: false
    t.bigint "workspace_id"
    t.index ["confirmation_code"], name: "index_meta_user_requests_on_confirmation_code", unique: true, where: "(confirmation_code IS NOT NULL)"
    t.index ["kind", "status"], name: "index_meta_user_requests_on_kind_and_status"
    t.index ["meta_user_id"], name: "index_meta_user_requests_on_meta_user_id"
    t.index ["workspace_id"], name: "index_meta_user_requests_on_workspace_id"
    t.check_constraint "kind::text <> 'data_deletion'::text OR confirmation_code IS NOT NULL", name: "meta_user_requests_deletion_code_check"
    t.check_constraint "kind::text = ANY (ARRAY['deauthorize'::character varying, 'data_deletion'::character varying]::text[])", name: "meta_user_requests_kind_check"
    t.check_constraint "status::text = ANY (ARRAY['received'::character varying, 'completed'::character varying, 'unresolved'::character varying]::text[])", name: "meta_user_requests_status_check"
  end

  create_table "notifications", force: :cascade do |t|
    t.text "body"
    t.datetime "created_at", null: false
    t.string "kind", null: false
    t.string "link"
    t.datetime "read_at"
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.bigint "workspace_id", null: false
    t.index ["user_id", "created_at"], name: "index_notifications_on_user_id_and_created_at"
    t.index ["user_id", "read_at"], name: "index_notifications_on_user_id_and_read_at"
    t.index ["user_id"], name: "index_notifications_on_user_id"
    t.index ["workspace_id"], name: "index_notifications_on_workspace_id"
    t.check_constraint "kind::text = ANY (ARRAY['campaign_completed'::character varying::text, 'member_joined'::character varying::text, 'inbound_message'::character varying::text, 'system'::character varying::text])", name: "notifications_kind_check"
  end

  create_table "phone_numbers", force: :cascade do |t|
    t.bigint "assigned_user_id"
    t.string "code_verification_status"
    t.datetime "created_at", null: false
    t.datetime "deactivated_at"
    t.string "display_name"
    t.string "display_phone_number"
    t.string "messaging_tier"
    t.jsonb "meta_business_profile", default: {}, null: false
    t.string "meta_phone_number_id"
    t.string "meta_status"
    t.string "name_status"
    t.string "purpose", default: "shared", null: false
    t.string "quality_rating"
    t.datetime "registered_at"
    t.datetime "updated_at", null: false
    t.string "verification_code_method"
    t.datetime "verification_requested_at"
    t.bigint "waba_id"
    t.bigint "workspace_id", null: false
    t.index ["assigned_user_id"], name: "index_phone_numbers_on_assigned_user_id"
    t.index ["meta_phone_number_id"], name: "index_phone_numbers_on_meta_phone_number_id", unique: true, where: "(meta_phone_number_id IS NOT NULL)"
    t.index ["waba_id"], name: "index_phone_numbers_on_waba_id"
    t.index ["workspace_id"], name: "index_phone_numbers_on_workspace_id"
    t.index ["workspace_id"], name: "index_phone_numbers_one_campaign_line", unique: true, where: "((purpose)::text = 'campaign'::text)"
    t.check_constraint "purpose::text = ANY (ARRAY['shared'::character varying, 'personal'::character varying, 'campaign'::character varying]::text[])", name: "phone_numbers_purpose_check"
    t.check_constraint "verification_code_method IS NULL OR (verification_code_method::text = ANY (ARRAY['SMS'::character varying, 'VOICE'::character varying]::text[]))", name: "phone_numbers_verification_code_method_check"
  end

  create_table "segments", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.string "status", default: "all", null: false
    t.string "tags_exclude", default: [], null: false, array: true
    t.string "tags_include", default: [], null: false, array: true
    t.datetime "updated_at", null: false
    t.boolean "window_only", default: false, null: false
    t.bigint "workspace_id", null: false
    t.index ["workspace_id", "name"], name: "index_segments_on_workspace_id_and_name", unique: true
    t.index ["workspace_id"], name: "index_segments_on_workspace_id"
    t.check_constraint "status::text = ANY (ARRAY['all'::character varying::text, 'opted_in'::character varying::text, 'opted_out'::character varying::text, 'unknown'::character varying::text])", name: "segments_status_check"
  end

  create_table "users", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "disabled_at"
    t.string "email", null: false
    t.string "name", null: false
    t.string "password_digest", null: false
    t.string "role", default: "member", null: false
    t.datetime "updated_at", null: false
    t.bigint "workspace_id", null: false
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["workspace_id"], name: "index_users_on_workspace_id"
    t.check_constraint "email::text = lower(email::text)", name: "users_email_lower_check"
    t.check_constraint "role::text = ANY (ARRAY['owner'::character varying::text, 'member'::character varying::text])", name: "users_role_check"
  end

  create_table "wabas", force: :cascade do |t|
    t.text "access_token"
    t.datetime "account_review_at"
    t.string "account_review_status"
    t.datetime "capability_updated_at"
    t.datetime "connected_at"
    t.text "connection_error"
    t.string "connection_status", default: "not_connected", null: false
    t.datetime "created_at", null: false
    t.string "currency"
    t.datetime "disconnected_at"
    t.integer "max_phone_numbers"
    t.string "messaging_tier"
    t.bigint "meta_business_id"
    t.string "meta_system_user_id"
    t.string "name"
    t.boolean "primary", default: true, null: false
    t.datetime "reconnected_at"
    t.datetime "subscribed_at"
    t.string "timezone_id"
    t.datetime "token_checked_at"
    t.string "token_source", default: "embedded_signup", null: false
    t.datetime "token_verified_at"
    t.datetime "updated_at", null: false
    t.string "waba_id", null: false
    t.bigint "workspace_id", null: false
    t.index ["meta_business_id"], name: "index_wabas_on_meta_business_id"
    t.index ["waba_id"], name: "index_wabas_on_waba_id", unique: true
    t.index ["workspace_id"], name: "index_wabas_on_workspace_id"
    t.index ["workspace_id"], name: "index_wabas_one_primary_per_workspace", unique: true, where: "\"primary\""
    t.check_constraint "connection_status::text = ANY (ARRAY['not_connected'::character varying, 'connecting'::character varying, 'connected'::character varying, 'connection_lost'::character varying, 'disconnected'::character varying]::text[])", name: "wabas_connection_status_check"
    t.check_constraint "token_source::text = ANY (ARRAY['manual'::character varying, 'embedded_signup'::character varying]::text[])", name: "wabas_token_source_check"
  end

  create_table "webhook_events", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "dedupe_key", null: false
    t.datetime "event_at"
    t.jsonb "payload", null: false
    t.datetime "processed_at"
    t.text "processing_error"
    t.datetime "updated_at", null: false
    t.bigint "waba_id"
    t.index ["dedupe_key"], name: "index_webhook_events_on_dedupe_key", unique: true
    t.index ["waba_id"], name: "index_webhook_events_on_waba_id"
  end

  create_table "workspaces", force: :cascade do |t|
    t.text "access_token"
    t.string "account_review_status"
    t.boolean "auto_reply_enabled", default: false, null: false
    t.jsonb "auto_reply_rules", default: [], null: false
    t.string "business_phone_number"
    t.text "business_profile"
    t.datetime "connected_at"
    t.text "connection_error"
    t.string "connection_status", default: "not_connected", null: false
    t.datetime "created_at", null: false
    t.datetime "disconnected_at"
    t.boolean "force_mock", default: false, null: false
    t.string "inbox_visibility", default: "shared", null: false
    t.string "meta_business_id"
    t.string "meta_business_name"
    t.jsonb "meta_business_profile", default: {}, null: false
    t.string "meta_system_user_id"
    t.string "mode", default: "mock", null: false
    t.string "name", null: false
    t.string "phone_number_id"
    t.string "quality_rating", default: "GREEN", null: false
    t.datetime "reconnected_at"
    t.datetime "suspended_at"
    t.string "token_source", default: "manual", null: false
    t.datetime "token_verified_at"
    t.text "two_step_pin"
    t.datetime "updated_at", null: false
    t.string "waba_id"
    t.index ["meta_system_user_id"], name: "index_workspaces_on_meta_system_user_id", where: "(meta_system_user_id IS NOT NULL)"
    t.index ["phone_number_id"], name: "index_workspaces_on_phone_number_id", unique: true, where: "(phone_number_id IS NOT NULL)"
    t.check_constraint "connection_status::text = ANY (ARRAY['not_connected'::character varying, 'connecting'::character varying, 'connected'::character varying, 'connection_lost'::character varying, 'disconnected'::character varying]::text[])", name: "workspaces_connection_status_check"
    t.check_constraint "inbox_visibility::text = ANY (ARRAY['shared'::character varying, 'private'::character varying]::text[])", name: "workspaces_inbox_visibility_check"
    t.check_constraint "mode::text = ANY (ARRAY['mock'::character varying::text, 'live'::character varying::text])", name: "workspaces_mode_check"
    t.check_constraint "quality_rating::text = ANY (ARRAY['GREEN'::character varying::text, 'YELLOW'::character varying::text, 'RED'::character varying::text])", name: "workspaces_quality_check"
    t.check_constraint "token_source::text = ANY (ARRAY['manual'::character varying, 'embedded_signup'::character varying]::text[])", name: "workspaces_token_source_check"
  end

  add_foreign_key "admin_audit_logs", "admin_users"
  add_foreign_key "campaigns", "message_templates"
  add_foreign_key "campaigns", "phone_numbers"
  add_foreign_key "campaigns", "workspaces"
  add_foreign_key "canned_replies", "workspaces"
  add_foreign_key "connection_events", "wabas"
  add_foreign_key "connection_events", "workspaces"
  add_foreign_key "consent_events", "contacts"
  add_foreign_key "consent_events", "workspaces"
  add_foreign_key "contacts", "workspaces"
  add_foreign_key "conversation_notes", "conversations"
  add_foreign_key "conversation_notes", "users"
  add_foreign_key "conversations", "contacts"
  add_foreign_key "conversations", "phone_numbers"
  add_foreign_key "conversations", "users", column: "assigned_user_id", on_delete: :nullify
  add_foreign_key "conversations", "workspaces"
  add_foreign_key "invitations", "users", column: "invited_by_id", on_delete: :nullify
  add_foreign_key "invitations", "workspaces"
  add_foreign_key "message_reactions", "messages"
  add_foreign_key "message_reactions", "users"
  add_foreign_key "message_reactions", "workspaces"
  add_foreign_key "message_templates", "workspaces"
  add_foreign_key "messages", "campaigns"
  add_foreign_key "messages", "contacts"
  add_foreign_key "messages", "phone_numbers"
  add_foreign_key "messages", "workspaces"
  add_foreign_key "meta_businesses", "workspaces"
  add_foreign_key "meta_user_requests", "workspaces"
  add_foreign_key "notifications", "users"
  add_foreign_key "notifications", "workspaces"
  add_foreign_key "phone_numbers", "users", column: "assigned_user_id", on_delete: :nullify
  add_foreign_key "phone_numbers", "wabas"
  add_foreign_key "phone_numbers", "workspaces"
  add_foreign_key "segments", "workspaces"
  add_foreign_key "users", "workspaces", on_delete: :cascade
  add_foreign_key "wabas", "meta_businesses"
  add_foreign_key "wabas", "workspaces"
  add_foreign_key "webhook_events", "wabas"
end
