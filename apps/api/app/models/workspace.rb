class Workspace < ApplicationRecord
  has_many :users, dependent: :destroy
  has_many :invitations, dependent: :destroy
  has_many :notifications, dependent: :destroy
  has_many :contacts, dependent: :destroy
  has_many :conversations, dependent: :destroy
  has_many :canned_replies, dependent: :destroy
  # Campaigns must go before templates: MessageTemplate restricts destroy while
  # campaigns reference it, and dependent-destroy runs in declaration order — the
  # reverse order silently aborts each template destroy, then the workspace row
  # delete dies on the message_templates FK.
  has_many :campaigns, dependent: :destroy
  has_many :message_templates, dependent: :destroy
  has_many :messages, dependent: :destroy
  has_many :segments, dependent: :destroy
  # Asset graph (Workspace → Business → WABA → Phone). Order matters again:
  # wabas reference meta_businesses, so the WABAs go first; both go before
  # phone_numbers, whose waba_id is nullified by the WABA destroy.
  has_many :wabas, dependent: :destroy
  has_many :meta_businesses, dependent: :destroy
  # The WABA a line falls back to when it names none of its own — and the only
  # WABA whose credentials may fall back to the legacy workspace columns.
  has_one :primary_waba, -> { where(primary: true) }, class_name: "Waba", inverse_of: :workspace, dependent: nil
  # Last on purpose: conversations and messages reference phone_numbers, so they
  # must be destroyed first or the FK blocks the row deletes.
  has_many :phone_numbers, dependent: :destroy

  MODES = %w[mock live].freeze
  QUALITY_RATINGS = %w[GREEN YELLOW RED].freeze
  INBOX_VISIBILITIES = %w[shared private].freeze
  # The onboarding lifecycle of the WhatsApp connection (docs/TECH_PROVIDER.md).
  # Distinct from `mode`: this is how far the customer got, not which transport
  # a send takes. Nothing in the send path branches on it.
  CONNECTION_STATUSES = %w[not_connected connecting connected connection_lost disconnected].freeze
  TOKEN_SOURCES = %w[manual embedded_signup].freeze

  encrypts :access_token
  encrypts :two_step_pin

  validates :name, presence: true
  validates :mode, inclusion: { in: MODES }
  validates :quality_rating, inclusion: { in: QUALITY_RATINGS }
  validates :inbox_visibility, inclusion: { in: INBOX_VISIBILITIES }
  validates :connection_status, inclusion: { in: CONNECTION_STATUSES }
  validates :token_source, inclusion: { in: TOKEN_SOURCES }

  before_save :sync_mode_column
  # The legacy phone_number_id/business_phone_number columns stay the credential
  # source of truth (same back-compat posture as `mode`); the default
  # phone_numbers row mirrors them so webhook routing and per-line data key on a
  # real row from day one.
  # token_verified_at is in the trigger list because the go-live runbook's
  # "verify connection" step is the first save after ENV credentials appear —
  # the moment the default row can learn its resolved Meta id.
  after_save :sync_default_phone_number,
             if: -> {
               previously_new_record? || saved_change_to_phone_number_id? ||
                 saved_change_to_business_phone_number? || saved_change_to_token_verified_at?
             }

  # Live is a fact, not a setting: a workspace is live exactly when credentials
  # resolve (workspace columns or ENV) and it isn't pinned to mock. Filling in
  # `.env` flips the whole product to live with no further toggles — and a
  # workspace can never claim "live" while silently sending through the mock.
  def live? = !force_mock? && credentials.configured?

  # Meta rates quality PER LINE; there is no account-level rating to read. The
  # `quality_rating` column is a leftover from the single-number era and is now
  # written by nothing the customer sees, so the card derives the account view
  # from the lines instead — worst rating wins, because the worst line is the
  # one that gets templates paused and numbers restricted.
  #
  # Only REGISTERED lines count: an unregistered number cannot send, so its
  # rating describes nothing the customer is currently doing. No registered
  # lines, or none Meta has rated yet, is honestly "UNKNOWN".
  QUALITY_ORDER = %w[RED YELLOW GREEN].freeze

  def derived_quality_rating
    rated = phone_numbers.filter_map do |number|
      number.quality_rating if number.registered_at.present? && QUALITY_ORDER.include?(number.quality_rating)
    end
    rated.min_by { |rating| QUALITY_ORDER.index(rating) } || "UNKNOWN"
  end

  def credentials = Whatsapp::Credentials.for(self)

  # How far this workspace got through connecting — the onboarding lifecycle,
  # NOT the transport. `live?` still decides mock vs real sending, and nothing
  # in the send path reads this.
  #
  # Only the default (`not_connected`) is derived. Every other value was
  # written by something that knows more than the columns do: Embedded Signup,
  # a Meta webhook, a failed token. The derivation exists for the ENV-credential
  # workspace of docs/GO_LIVE.md, which never runs any of that and would
  # otherwise report "not connected" while happily sending.
  def connection_state
    return connection_status unless connection_status == "not_connected"

    credentials.configured? ? "connected" : "not_connected"
  end

  def connected? = connection_state == "connected"

  # Onboarding gate. `force_mock` doubles as "I chose to explore in demo mode" —
  # a deliberate demo must not be re-prompted on every page load.
  def needs_onboarding? = !force_mock? && connection_state == "not_connected"

  def connected_via_embedded_signup? = token_source == "embedded_signup" && connected?

  # Connected through Meta::MockEmbeddedSignup: the ids and token are fabricated
  # and carry its "mock-" prefix, which no real Meta id ever does. Worth being
  # able to name, because turning demo mode off here would make live? true and
  # point every send at the real Graph API with a token that doesn't exist.
  def simulated_connection? = token_source == "embedded_signup" && waba_id.to_s.start_with?("mock-")

  # Meta stopped accepting our token (Cloud API error 190, a failed verify, or
  # a WABA-level webhook). The credentials stay on the row: reconnecting must
  # not cost the customer their contacts, threads or templates.
  def connection_lost!(reason)
    update!(connection_status: "connection_lost", connection_error: reason.to_s.presence, token_verified_at: nil)
    # Dual-write while the columns are still authoritative: a WABA row left
    # reading "connected" after Meta cut us off would become a lie the moment
    # the asset graph starts driving the UI.
    primary_waba&.update!(connection_status: "connection_lost", connection_error: reason.to_s.presence,
                          token_verified_at: nil)
  end

  # The other half of connection_lost!: a token that answers Meta again proves
  # the connection recovered, and leaving the alarm up after that is a lie the
  # customer has to clear by hand. Deliberately narrow — it only ever lifts
  # `connection_lost`, so it can never resurrect a workspace the customer
  # disconnected on purpose or one that never connected at all.
  def connection_restored!
    was_lost = connection_status == "connection_lost"
    update!(token_verified_at: Time.current,
            connection_status: was_lost ? "connected" : connection_status,
            connection_error: was_lost ? nil : connection_error)
    primary_waba&.connection_restored! if was_lost
    was_lost
  end

  # Six digits, generated once and kept: Meta asks for the same PIN again to
  # re-register a number or migrate it between WABAs.
  def two_step_pin!
    return two_step_pin if two_step_pin.present?

    update!(two_step_pin: format("%06d", SecureRandom.random_number(1_000_000)))
    two_step_pin
  end

  # The workspace's primary line (the one mirroring the legacy connection
  # columns). Self-healing: the row is created on save, but a callback-skipping
  # writer (insert_all, console surgery) could leave a gap — without this, every
  # send job and thread create would crash on nil.
  def default_phone_number
    phone_numbers.order(:id).first || (sync_default_phone_number unless new_record?)
  end

  # Where campaigns leave from: the dedicated campaign line when one exists
  # (quality-rating isolation — a bad blast must not throttle conversational
  # lines), else the default. Uniqueness of the campaign line is DB-enforced.
  # A live workspace never blasts through a line with no Meta id of its own —
  # the send would silently ride the default number's credentials, which is the
  # exact exposure the campaign line exists to prevent.
  # A retired line is skipped here as well as demoted on retirement: the demote
  # keeps the DB slot free, this keeps a line retired by any other route (console
  # surgery, a future bulk path) from becoming the sender of a blast.
  def campaign_phone_number
    line = phone_numbers.active.find_by(purpose: "campaign")
    return default_phone_number if line.nil? || (live? && line.meta_phone_number_id.blank?)

    line
  end

  # A private inbox partitions who on the team can see a thread — it does NOT
  # split the thread. The workspace has one phone number, so the customer always
  # sees one chat with the business and every message stays on one conversation
  # row; visibility is the only thing that narrows. Owners keep the full view.
  def private_inbox? = inbox_visibility == "private"

  # Operator-console kill switch: a suspended workspace's users cannot log in.
  def suspended? = suspended_at.present?

  def suspend!
    update!(suspended_at: suspended_at || Time.current)
  end

  def unsuspend!
    update!(suspended_at: nil)
  end

  # A botched live setup: some credentials present but not enough to send.
  # Distinct from a clean mock workspace (nothing configured, clearly demoing) —
  # this state means someone tried to connect and a campaign would silently
  # mock-blast while they believe it's real.
  def connection_incomplete?
    return false if force_mock? || live?

    credentials.access_token.present? || credentials.phone_number_id.present?
  end

  private

  # The mode column stays for back-compat (CHECK constraint, existing queries)
  # but is derived — no code branches on it.
  def sync_mode_column
    self.mode = live? ? "live" : "mock"
  end

  def sync_default_phone_number
    number = phone_numbers.order(:id).first || phone_numbers.build
    # Mirror the RESOLVED Meta id (workspace column → ENV), not the raw column:
    # an ENV-configured workspace whose row carried NULL was unreachable by
    # webhooks — inbound STOPs were dropped as unroutable while campaigns kept
    # sending. Legal failure, not a cosmetic one.
    resolved = credentials.phone_number_id
    # Shared-ENV multi-tenant install: every workspace resolves the same ENV id,
    # but only one row may hold it. First legitimate holder keeps it; never
    # fight over the unique index.
    if resolved.present? && PhoneNumber.where(meta_phone_number_id: resolved).where.not(workspace_id: id).exists?
      resolved = nil
    end
    # Window reset on a Meta-number change rides PhoneNumber#clear_line_windows.
    number.update!(meta_phone_number_id: resolved, display_phone_number: business_phone_number)
    number
  rescue ActiveRecord::RecordNotUnique
    # Lost the race for the resolved id — keep the row unlinked rather than fail
    # the workspace save.
    number.update!(meta_phone_number_id: nil, display_phone_number: business_phone_number)
    number
  end
end
