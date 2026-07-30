# A registered WhatsApp business phone number — the unit Meta actually scopes
# conversations, the 24h window, and quality rating to. Every workspace holds
# exactly one default row today (mirrored from its legacy columns by
# Workspace#sync_default_phone_number); multi-number support builds on this
# table without another re-key.
class PhoneNumber < ApplicationRecord
  belongs_to :workspace
  # Restrict, not destroy: removing a line must never take customer threads or
  # message history with it. Workspace-level destroy is unaffected — it removes
  # conversations and messages before it reaches this table (see Workspace).
  has_many :conversations, dependent: :restrict_with_error
  has_many :messages, dependent: :restrict_with_error

  validates :meta_phone_number_id, uniqueness: true, allow_nil: true
end
