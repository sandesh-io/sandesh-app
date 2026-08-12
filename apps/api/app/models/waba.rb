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
  SIMULATED_PREFIX = "mock-".freeze

  belongs_to :workspace
  belongs_to :meta_business, optional: true
  # Nullify: a line outlives the WABA row it was pointed at. Losing the link
  # degrades that line to the workspace fallback, which is the pre-asset-graph
  # behaviour — losing the line would take its threads and history.
  has_many :phone_numbers, dependent: :nullify
  # dependent: :destroy and not :nullify — the history is about this account,
  # and workspace_id is denormalised onto it so an orphan row would claim to be
  # a tenant's connection history without saying whose account it described.
  has_many :connection_events, dependent: :destroy

  encrypts :access_token

  # One registration covering both, not an after_create_commit plus an
  # after_update_commit: ActiveSupport dedupes callbacks by filter, so naming
  # the same method twice silently keeps only the last one — and the create
  # half disappears without a word.
  #
  # After commit, so a rolled-back transition leaves no trace of having
  # happened.
  after_commit :record_connection_event, on: %i[create update], if: :saved_change_to_connection_status?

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
  # Fabricated ids carry a prefix no Meta id ever uses (see #simulated?). Split
  # here rather than at each call site so the prefix stays one fact: a demo
  # connection must not count against Meta's onboarding cap or appear in
  # platform health, because Meta has never heard of it.
  scope :simulated, -> { where("waba_id LIKE ?", "#{SIMULATED_PREFIX}%") }
  scope :real, -> { where.not("waba_id LIKE ?", "#{SIMULATED_PREFIX}%") }

  # Meta's daily-conversation tiers, rendered the way the customer counts them:
  # unique recipients they may start a conversation with in a rolling 24 hours.
  # Vocabulary verified against Meta's live reference 2026-08-07 —
  # `whatsapp_business_manager_messaging_limit` on the WABA node and
  # `max_daily_conversations_per_business` in the business_capability_update
  # webhook, which share it.
  TIER_LABELS = {
    "TIER_50" => "50 customers/24h",
    "TIER_250" => "250 customers/24h",
    "TIER_1K" => "1K customers/24h",
    "TIER_2K" => "2K customers/24h",
    "TIER_10K" => "10K customers/24h",
    "TIER_100K" => "100K customers/24h",
    "TIER_UNLIMITED" => "Unlimited",
    "UNTIERED" => "Unlimited"
  }.freeze

  def connected? = connection_status == "connected"

  # The token Meta will actually accept for THIS account. Same fail-closed rule
  # Whatsapp::Credentials applies and for the same reason: the legacy workspace
  # columns hold the PRIMARY WABA's token, so a second WABA falling back to them
  # would probe the first account's health and report it as its own.
  def resolved_access_token
    return access_token.presence unless primary?

    access_token.presence || workspace.credentials.access_token.presence
  end

  # Meta stopped accepting this account's token. Credentials stay on the row —
  # reconnecting must never cost the customer their contacts, threads or
  # templates (docs/TECH_PROVIDER.md).
  def connection_lost!(reason)
    update!(connection_status: "connection_lost", connection_error: reason.to_s.presence, token_verified_at: nil)
  end

  # A round trip that worked is proof the connection recovered, so it has to
  # clear the alarm as well as raise it — otherwise a workspace that reconnected
  # keeps showing "Connection lost" until someone presses a button.
  def connection_restored!
    update!(connection_status: "connected", connection_error: nil, token_verified_at: Time.current)
  end

  # Nil, not a guess: until Meta has told us the tier — by webhook or by the
  # Graph read at sync — we do not know it, and the dashboard has to say so
  # rather than invent a number the customer will plan a campaign around.
  def messaging_tier_label = TIER_LABELS[messaging_tier.to_s]

  # Fabricated by Meta::MockEmbeddedSignup — no Meta id ever carries this prefix.
  def simulated? = waba_id.to_s.start_with?(SIMULATED_PREFIX)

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
    stamp_connection(record)
    record.save!
    record
  end

  # A reconnect is a recovery, not a new customer. Overwriting connected_at
  # would destroy the only record of when this account first connected — and
  # it would be destroyed by the act of recovering from a revoked token, which
  # is precisely when nobody is looking at it.
  def self.stamp_connection(record)
    record.reconnected_at = Time.current if record.connected_at.present?
    record.connected_at ||= Time.current
  end
  private_class_method :stamp_connection

  private

  # Recorded here rather than at the six call sites that flip a connection
  # status (send failure, health probe, webhook, verify button, deauthorize
  # callback, reconnect), because the one that forgot would be invisible until
  # someone went looking for it during an incident.
  #
  # Never raises: losing the audit trail is bad, but taking down a reconnect to
  # protect it would be worse.
  def record_connection_event
    from, to = saved_change_to_connection_status
    # On create the "previous" value is the column default, which was never a
    # state this account was in — the row did not exist. nil says that.
    from = nil if previously_new_record?

    ConnectionEvent.create!(waba: self, workspace_id: workspace_id, from_status: from,
                            to_status: to, reason: connection_error.presence)
  rescue StandardError => e
    Rails.error.report(e, context: { waba_id: id, to_status: connection_status })
  end

  def reset_workspace_association
    association(:workspace).target&.association(:primary_waba)&.reset
  end
end
