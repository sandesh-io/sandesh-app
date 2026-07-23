class CreateAdminAuditLogs < ActiveRecord::Migration[8.1]
  def change
    create_table :admin_audit_logs do |t|
      # No cascade: deleting an admin must never erase the audit trail.
      t.references :admin_user, null: false, foreign_key: true, index: false
      t.string :action, null: false
      t.string :target_type
      t.bigint :target_id
      t.jsonb :metadata, null: false, default: {}
      t.string :ip
      t.datetime :created_at, null: false
      t.index %i[admin_user_id created_at]
      t.index %i[target_type target_id]
    end
  end
end
