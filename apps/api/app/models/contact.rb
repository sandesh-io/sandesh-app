class Contact < ApplicationRecord
  belongs_to :workspace
  has_many :messages, dependent: :destroy
  has_many :conversations, dependent: :destroy
  has_many :consent_events, dependent: :destroy

  OPT_IN_STATUSES = %w[opted_in opted_out unknown].freeze
  CSW_DURATION = 24.hours # Cloud API customer-service window

  # Set by the consent transition methods so the audit event carries the right
  # source; falls back to opt_in_source for opt-ins recorded on create/import.
  attr_accessor :consent_source

  validates :name, presence: true
  validates :wa_id, presence: true,
                    format: { with: /\A\d{8,15}\z/, message: "must be E.164 digits without '+'" },
                    uniqueness: { scope: :workspace_id }
  validates :opt_in_status, inclusion: { in: OPT_IN_STATUSES }

  scope :opted_in, -> { where(opt_in_status: "opted_in") }
  scope :tagged, ->(tag) { tag.present? ? where("? = ANY(tags)", tag) : all }

  # Every consent transition is logged from HERE — so manual entry, CSV import,
  # bulk actions, and STOP-reply opt-outs all land one evidenced audit event.
  after_save :log_consent_change, if: :saved_change_to_opt_in_status?

  # Consent transitions keep their evidence — required under AU Spam Act / UK PECR.
  def opt_in!(source:)
    self.consent_source = source
    update!(opt_in_status: "opted_in", opted_in_at: Time.current, opt_in_source: source)
  end

  def opt_out!(source: nil)
    self.consent_source = source
    update!(opt_in_status: "opted_out")
  end

  def window_open?
    last_inbound_at.present? && last_inbound_at > CSW_DURATION.ago
  end

  private

  def log_consent_change
    return unless %w[opted_in opted_out].include?(opt_in_status)

    source = consent_source
    source ||= opt_in_source if opt_in_status == "opted_in" # opt-outs don't inherit the opt-in source
    consent_events.create!(workspace:, event: opt_in_status, source:)
  ensure
    self.consent_source = nil
  end
end
