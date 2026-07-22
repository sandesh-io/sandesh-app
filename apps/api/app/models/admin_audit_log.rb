# Append-only trail of operator actions. Every mutating Admin:: endpoint writes
# one row; nothing updates or deletes them.
class AdminAuditLog < ApplicationRecord
  belongs_to :admin_user

  validates :action, presence: true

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
