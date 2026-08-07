# The Meta Business Manager account that owns a customer's WABAs
# (`owner_business_info` on the WABA node). Second link in the asset graph
# Workspace → Business → WABA → Phone.
#
# It exists as a row rather than a column because business verification is the
# gate on everything above the unverified messaging cap, and because one
# business can own several WABAs — which is exactly the shape a column can't
# hold.
class MetaBusiness < ApplicationRecord
  # Meta's `business_verification_status` vocabulary on the WABA node (verified
  # against the live reference 2026-08-07), lowercased, plus our own "unknown"
  # for a business we have never successfully read. Mirrors the DB CHECK.
  VERIFICATION_STATUSES = %w[
    unknown
    expired failed ineligible not_verified pending pending_need_more_info
    pending_submission rejected revoked verified
  ].freeze

  # Meta is waiting on the customer, and the customer is the only one who can
  # move it. Kept apart from the other pending states because "we're reviewing
  # it" and "send us your documents" are opposite instructions.
  ACTION_REQUIRED_STATUSES = %w[pending_need_more_info pending_submission not_verified].freeze

  # Verification is over and the answer was no. Re-applying is a fresh start,
  # not a wait.
  FAILED_STATUSES = %w[expired failed ineligible rejected revoked].freeze

  # What the customer reads. Meta's raw enum is stored, never rendered.
  VERIFICATION_LABELS = {
    "unknown" => "Not checked yet",
    "expired" => "Verification expired",
    "failed" => "Verification failed",
    "ineligible" => "Not eligible for verification",
    "not_verified" => "Not verified",
    "pending" => "Verification in review",
    "pending_need_more_info" => "Meta needs more information",
    "pending_submission" => "Verification not submitted",
    "rejected" => "Verification rejected",
    "revoked" => "Verification revoked",
    "verified" => "Verified"
  }.freeze

  belongs_to :workspace
  # Nullify, not destroy: losing the business record must never take the WABA
  # (and with it every line's credentials) with it.
  has_many :wabas, dependent: :nullify

  validates :meta_business_id, presence: true, uniqueness: true
  validates :verification_status, inclusion: { in: VERIFICATION_STATUSES }

  def verified? = verification_status == "verified"
  def verification_action_required? = ACTION_REQUIRED_STATUSES.include?(verification_status)
  def verification_failed? = FAILED_STATUSES.include?(verification_status)
  def verification_label = VERIFICATION_LABELS.fetch(verification_status, "Not checked yet")

  # Meta ships this enum uppercase on some surfaces and lowercase on others.
  # Anything outside the vocabulary is a value we can't render or reason about —
  # returning nil leaves the caller's existing status alone rather than
  # replacing a real answer with a guess.
  def self.normalize_verification(raw)
    status = raw.to_s.strip.downcase.presence
    status if VERIFICATION_STATUSES.include?(status)
  end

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
    if (status = normalize_verification(verification_status))
      business.verification_status = status
      # First moment we ever saw Meta call this business verified. Not touched
      # again on later reads, and not cleared if verification later lapses —
      # it's the date the customer passed, which stays true.
      business.verified_at ||= Time.current if status == "verified"
    end
    business.save!
    business
  rescue ActiveRecord::RecordNotUnique
    # Lost a race with a concurrent connect. Re-read; if it landed on another
    # workspace, the rule above still applies.
    business = find_by(meta_business_id: meta_business_id)
    business if business&.workspace_id == workspace.id
  end
end
