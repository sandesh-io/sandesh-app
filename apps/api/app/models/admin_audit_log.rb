# Append-only trail of operator actions. Every mutating Admin:: endpoint writes
# one row; nothing updates or deletes them.
class AdminAuditLog < ApplicationRecord
  belongs_to :admin_user

  validates :action, presence: true

  # Enforce append-only in the model, not just by convention: a persisted row
  # can never be updated or destroyed through ActiveRecord.
  def readonly? = persisted?

  before_destroy { raise ActiveRecord::ReadOnlyRecord, "admin_audit_logs are append-only" }

  def self.record!(admin:, action:, target: nil, metadata: {}, ip: nil)
    create!(
      admin_user: admin,
      action:,
      target_type: target&.class&.name,
      target_id: target&.id,
      metadata:,
      ip:
    )
  end
end
