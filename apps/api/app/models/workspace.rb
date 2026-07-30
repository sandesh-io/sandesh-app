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
  # Last on purpose: conversations and messages reference phone_numbers, so they
  # must be destroyed first or the FK blocks the row deletes.
  has_many :phone_numbers, dependent: :destroy

  MODES = %w[mock live].freeze
  QUALITY_RATINGS = %w[GREEN YELLOW RED].freeze
  INBOX_VISIBILITIES = %w[shared private].freeze

  encrypts :access_token

  validates :name, presence: true
  validates :mode, inclusion: { in: MODES }
  validates :quality_rating, inclusion: { in: QUALITY_RATINGS }
  validates :inbox_visibility, inclusion: { in: INBOX_VISIBILITIES }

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

  def credentials = Whatsapp::Credentials.for(self)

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
  def campaign_phone_number
    line = phone_numbers.find_by(purpose: "campaign")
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
