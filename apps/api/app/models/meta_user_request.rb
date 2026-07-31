# One lifecycle callback from Meta about one Meta user: they removed the Sandesh
# app (deauthorize) or asked for their data back (data_deletion). Both are
# app-level — the signed_request names a person, not a workspace — so the row is
# recorded first and resolved to a workspace second.
#
# Rows stay `received` until something can resolve them. Nothing stores a Meta
# user id yet (that arrives with Embedded Signup), so today every callback is a
# durable receipt and the backlog drains when the linkage exists. Recording is
# deliberately not conditional on resolving: an unresolvable deletion request is
# still a record we must be able to produce.
class MetaUserRequest < ApplicationRecord
  KINDS = %w[deauthorize data_deletion].freeze
  STATUSES = %w[received completed unresolved].freeze

  belongs_to :workspace, optional: true

  validates :kind, inclusion: { in: KINDS }
  validates :status, inclusion: { in: STATUSES }
  validates :meta_user_id, presence: true
  validates :confirmation_code, presence: true, if: -> { kind == "data_deletion" }

  scope :pending, -> { where(status: "received") }

  # 128 bits: the code is the only credential on the public status page, so it
  # has to be unguessable, not merely unique.
  def self.open_deletion!(meta_user_id:, payload:)
    create!(kind: "data_deletion", meta_user_id:, payload:, confirmation_code: SecureRandom.hex(16))
  end

  def self.record_deauthorization!(meta_user_id:, payload:)
    create!(kind: "deauthorize", meta_user_id:, payload:)
  end
end
