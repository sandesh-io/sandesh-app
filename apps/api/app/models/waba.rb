# A WhatsApp Business Account — the node Meta actually scopes the access token,
# the template library and the phone numbers to. Third link in the asset graph
# Workspace → Business → WABA → Phone.
#
# The credential lives HERE, not on the workspace: Meta issues a token per WABA,
# so a workspace holding two WABAs holds two tokens. The workspaces columns are
# still authoritative back-compat (same posture as `workspaces.mode`) and
# Whatsapp::Credentials falls back to them — but only for the PRIMARY WABA. A
# second WABA's line resolves its own token or nothing; borrowing the first
# WABA's token would send on the wrong account, under the wrong quality rating,
# on the wrong bill.
class Waba < ApplicationRecord
  # Same lifecycle as the workspace column, and deliberately the same list —
  # the DB CHECK on both tables mirrors it.
  CONNECTION_STATUSES = Workspace::CONNECTION_STATUSES
  TOKEN_SOURCES = Workspace::TOKEN_SOURCES

  belongs_to :workspace
  belongs_to :meta_business, optional: true
  # Nullify: a line outlives the WABA row it was pointed at. Losing the link
  # degrades that line to the workspace fallback, which is the pre-asset-graph
  # behaviour — losing the line would take its threads and history.
  has_many :phone_numbers, dependent: :nullify

  encrypts :access_token

  # The workspace object that just connected is still in memory holding a cached
  # `primary_waba` — nil, because it was read before this row existed. Every
  # credential resolution through that object would keep returning the
  # pre-connection answer, and Meta::EmbeddedSignup resolves exactly that way one
  # line after writing this row.
  after_save :reset_workspace_association
  after_destroy :reset_workspace_association

  validates :waba_id, presence: true, uniqueness: true
  validates :connection_status, inclusion: { in: CONNECTION_STATUSES }
  validates :token_source, inclusion: { in: TOKEN_SOURCES }

  scope :primary, -> { where(primary: true) }

  def connected? = connection_status == "connected"

  # Fabricated by Meta::MockEmbeddedSignup — no Meta id ever carries this prefix.
  def simulated? = waba_id.to_s.start_with?("mock-")

  # Records a connection against this WABA, creating the row on first connect.
  # Returns nil when the WABA id belongs to another workspace: Meta's own
  # uniqueness lives on ids we don't control, so a claim is checked, never
  # assumed (the unique index is the backstop, not the gate).
  def self.record_connection!(workspace:, waba_id:, attributes: {}, business: nil)
    waba_id = waba_id.to_s.presence or return nil

    record = find_by(waba_id: waba_id)
    return nil if record && record.workspace_id != workspace.id

    record ||= new(workspace: workspace, waba_id: waba_id, primary: workspace.wabas.primary.none?)
    # Same object, not just the same id: it is the caller's `workspace` whose
    # cached primary_waba has to be dropped after the save.
    record.workspace = workspace
    record.meta_business = business if business
    # compact: a field Meta didn't return on THIS call is unknown, not empty —
    # blanking account_review_status on a reconnect would throw away the only
    # record of a review the customer already passed.
    record.assign_attributes(attributes.compact)
    # Not part of `attributes` precisely because compact would drop it: this
    # method only ever runs on a successful connect, so the last failure's
    # message is stale by definition.
    record.connection_error = nil
    record.save!
    record
  end

  private

  def reset_workspace_association
    association(:workspace).target&.association(:primary_waba)&.reset
  end
end
