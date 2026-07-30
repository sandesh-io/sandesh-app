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
  after_save :sync_default_phone_number,
             if: -> { previously_new_record? || saved_change_to_phone_number_id? || saved_change_to_business_phone_number? }

  # Live is a fact, not a setting: a workspace is live exactly when credentials
  # resolve (workspace columns or ENV) and it isn't pinned to mock. Filling in
  # `.env` flips the whole product to live with no further toggles — and a
  # workspace can never claim "live" while silently sending through the mock.
  def live? = !force_mock? && credentials.configured?

  def credentials = Whatsapp::Credentials.for(self)

  # The workspace's one sending line while the product is single-number.
  # Self-healing: the row is created on save, but a callback-skipping writer
  # (insert_all, console surgery) could leave a gap — without this, every send
  # job and thread create would crash on nil.
  def default_phone_number
    phone_numbers.order(:id).first || (sync_default_phone_number unless new_record?)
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
    # Re-pointing the row at a different Meta number (test → real, go-live from
    # mock): windows earned on the old line — often simulated traffic — have no
    # counterpart at Meta, and honouring one sends free-form text Meta rejects
    # with 131047. Clear the enforced (conversation) anchors for this line.
    if number.persisted? && number.meta_phone_number_id != phone_number_id
      number.conversations.update_all(last_inbound_at: nil, updated_at: Time.current)
    end
    number.update!(meta_phone_number_id: phone_number_id, display_phone_number: business_phone_number)
    number
  end
end
