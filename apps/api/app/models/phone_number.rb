# A registered WhatsApp business phone number — the unit Meta actually scopes
# conversations, the 24h window, and quality rating to. Every workspace holds a
# default row (mirrored from its legacy columns by
# Workspace#sync_default_phone_number); further lines are added from Settings.
#
# purpose picks the routing mechanism (discussion #41, Design A):
#   shared   — team line, Inbox::Router / manual claim decide who answers
#   personal — one member's front door; every thread on it auto-assigns to them
#   campaign — dedicated marketing sender, so a bad blast collects blocks on a
#              line no live conversation depends on
class PhoneNumber < ApplicationRecord
  PURPOSES = %w[shared personal campaign].freeze

  belongs_to :workspace
  # Which WhatsApp Business Account this line hangs off — the node that holds
  # the token it sends with. Optional: mock/demo workspaces and anything that
  # never connected have no WABA row, and a line must never be blocked from
  # existing by one.
  belongs_to :waba, optional: true
  belongs_to :assigned_user, class_name: "User", optional: true
  # Restrict, not destroy: removing a line must never take customer threads or
  # message history with it. Workspace-level destroy is unaffected — it removes
  # conversations and messages before it reaches this table (see Workspace).
  has_many :conversations, dependent: :restrict_with_error
  has_many :messages, dependent: :restrict_with_error

  validates :meta_phone_number_id, uniqueness: true, allow_nil: true
  # Only the default line may lack a Meta id (mock/demo workspaces aren't
  # connected yet, and its sends fall back to the workspace/ENV credentials).
  # A further line without one would silently send through the default number —
  # voiding the isolation it exists for and mis-attributing every message.
  validates :meta_phone_number_id, presence: true, unless: :default_line?
  validates :purpose, inclusion: { in: PURPOSES }
  validates :assigned_user, presence: { message: "is required for a personal line" },
                            if: -> { purpose == "personal" }
  validate :assigned_user_in_workspace

  # An assignee only means something on a personal line — clearing it on any
  # other purpose is what makes demoting personal → shared actually hand the
  # line back to the router (Message#routed_owner_id checks purpose too).
  before_validation { self.assigned_user_id = nil unless purpose == "personal" }

  # Every line on a connected workspace hangs off a WABA. Defaulted here — the
  # one place every writer goes through (Settings, PhoneNumberSync, Embedded
  # Signup, the default-line mirror) — rather than at each call site, where the
  # one that got missed would leave a line resolving credentials by fallback.
  # `||=`, so a line explicitly placed on a second WABA keeps it.
  before_validation { self.waba_id ||= workspace&.primary_waba&.id }

  # Re-pointing a row at a different Meta number (test → real, go-live from
  # mock): windows earned on the old line — often simulated traffic — have no
  # counterpart at Meta, and honouring one sends free-form text Meta rejects
  # with 131047. Clear the enforced (conversation) anchors for this line.
  before_update :clear_line_windows, if: :meta_phone_number_id_changed?

  # The default row mirrors the workspace's legacy credential columns — deleting
  # it would desync the connection settings. Extra lines delete freely (once
  # empty; the restrict guards above hold history).
  before_destroy :forbid_deleting_default_line

  # The workspace's first line is its default. Nil-safe for the very first row
  # a workspace ever builds (nothing persisted yet — that row IS the default).
  def default_line?
    first_id = workspace.phone_numbers.order(:id).pick(:id)
    first_id.nil? || first_id == id
  end

  def label
    display_name.presence || display_phone_number.presence || "Default line"
  end

  private

  def assigned_user_in_workspace
    return if assigned_user.nil? || assigned_user.workspace_id == workspace_id

    errors.add(:assigned_user, "must belong to this workspace")
  end

  def clear_line_windows
    conversations.update_all(last_inbound_at: nil, updated_at: Time.current)
    # Single-line workspace: every contact-level anchor was earned on this line,
    # so clear those too — otherwise a manually opened thread re-seeds from the
    # contact and resurrects the exact window this callback just cleared.
    unless workspace.phone_numbers.where.not(id: id).exists?
      workspace.contacts.update_all(last_inbound_at: nil, updated_at: Time.current)
    end
  end

  def forbid_deleting_default_line
    return if destroyed_by_association # workspace teardown removes every line
    return unless default_line?

    errors.add(:base, "The default line mirrors the workspace connection and can't be removed.")
    throw :abort
  end
end
