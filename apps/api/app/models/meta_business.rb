# The Meta Business Manager account that owns a customer's WABAs
# (`owner_business_info` on the WABA node). Second link in the asset graph
# Workspace → Business → WABA → Phone.
#
# It exists as a row rather than a column because business verification is the
# gate on everything above the unverified messaging cap, and because one
# business can own several WABAs — which is exactly the shape a column can't
# hold.
class MetaBusiness < ApplicationRecord
  VERIFICATION_STATUSES = %w[unknown not_verified pending verified failed].freeze

  belongs_to :workspace
  # Nullify, not destroy: losing the business record must never take the WABA
  # (and with it every line's credentials) with it.
  has_many :wabas, dependent: :nullify

  validates :meta_business_id, presence: true, uniqueness: true
  validates :verification_status, inclusion: { in: VERIFICATION_STATUSES }

  def verified? = verification_status == "verified"

  # Records what Meta reported for this business, creating the row on first
  # sight. Returns nil when the id is already held by ANOTHER workspace: an
  # agency can legitimately put two Sandesh workspaces behind one Business
  # Manager, and the WABA is still usable without a business row — handing the
  # second workspace the first one's row would not be.
  def self.record!(workspace:, meta_business_id:, name: nil, verification_status: nil)
    meta_business_id = meta_business_id.to_s.presence or return nil

    business = find_by(meta_business_id: meta_business_id)
    return nil if business && business.workspace_id != workspace.id

    business ||= new(workspace: workspace, meta_business_id: meta_business_id)
    business.name = name.presence || business.name
    business.verification_status = verification_status if VERIFICATION_STATUSES.include?(verification_status.to_s)
    business.save!
    business
  rescue ActiveRecord::RecordNotUnique
    # Lost a race with a concurrent connect. Re-read; if it landed on another
    # workspace, the rule above still applies.
    business = find_by(meta_business_id: meta_business_id)
    business if business&.workspace_id == workspace.id
  end
end
