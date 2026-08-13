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
  # Refused in both directions — deletion and retirement. Named here so the
  # controller can answer before touching the row instead of provoking the
  # callback just to read its message back.
  DEFAULT_LINE_LOCKED = "The default line mirrors the workspace connection and can't be removed.".freeze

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

  # Live lines. Sends resolve through this; the inbox and the settings list do
  # NOT — a retired line still holds threads, and hiding it would hide the
  # customer's own history.
  scope :active, -> { where(deactivated_at: nil) }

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

  def deactivated? = deactivated_at.present?

  # The one question every send path asks. A retired line is readable, listable
  # and still owns its threads — it just cannot originate another message.
  def sendable? = deactivated_at.nil?

  # Real Graph API or the mock, decided for THIS line. Meta scopes the access
  # token to the WABA, so a line hanging off a second WABA is live on its own
  # token — Workspace#live? only ever answers for the primary WABA's credentials
  # (Whatsapp::Credentials.resolve_token refuses to let a non-primary WABA fall
  # back to them). Gating the transport on the workspace therefore handed a
  # perfectly good second-WABA line MockClient the moment the PRIMARY token went
  # away: the campaign recorded "sent" and Meta never saw the message.
  #
  # Falls back to the workspace answer rather than replacing it, so this is only
  # ever MORE willing to send for real than the old gate. A line whose own
  # credentials don't resolve inside a live workspace goes to the real client and
  # fails visibly (Meta error 190 → connection_lost) instead of silently
  # simulating a delivery that never happened. Mock is reserved for a workspace
  # with no credentials anywhere — the demo case it exists for.
  #
  # force_mock stays workspace-wide on purpose: demo mode means the whole tenant.
  def live?
    return false if workspace.force_mock?

    Whatsapp::Credentials.for(workspace, phone_number: self).configured? || workspace.live?
  end

  # Retire the line locally. Pairs with Whatsapp::NumberDeregistration: that
  # call stops Meta accepting sends, this one stops Sandesh attempting them,
  # and NEITHER touches a conversation or a message. Deleting the row to
  # represent a Meta-side removal would take the customer's history with it.
  #
  # The default line is excluded for the same reason it can't be destroyed: it
  # mirrors the workspace's legacy credential columns, and retiring it would
  # leave the connection describing a line that no longer sends.
  def deactivate!
    return false if default_line?
    return true if deactivated?

    # A dead line must not keep the campaign slot. "Which line do campaigns
    # leave from" has exactly one answer, enforced by a partial unique index —
    # holding it from retirement would block the replacement the customer is
    # retiring this line in order to add.
    attributes = { deactivated_at: Time.current }
    attributes[:purpose] = "shared" if purpose == "campaign"
    update!(attributes)
    true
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

    errors.add(:base, DEFAULT_LINE_LOCKED)
    throw :abort
  end
end
