class Contact < ApplicationRecord
  belongs_to :workspace
  has_many :messages, dependent: :destroy
  has_many :conversations, dependent: :destroy

  OPT_IN_STATUSES = %w[opted_in opted_out unknown].freeze
  CSW_DURATION = 24.hours # Cloud API customer-service window

  validates :name, presence: true
  validates :wa_id, presence: true,
                    format: { with: /\A\d{8,15}\z/, message: "must be E.164 digits without '+'" },
                    uniqueness: { scope: :workspace_id }
  validates :opt_in_status, inclusion: { in: OPT_IN_STATUSES }

  scope :opted_in, -> { where(opt_in_status: "opted_in") }
  scope :tagged, ->(tag) { tag.present? ? where("? = ANY(tags)", tag) : all }

  # Consent transitions keep their evidence — required under AU Spam Act / UK PECR.
  def opt_in!(source:)
    update!(opt_in_status: "opted_in", opted_in_at: Time.current, opt_in_source: source)
  end

  def opt_out!
    update!(opt_in_status: "opted_out")
  end

  def window_open?
    last_inbound_at.present? && last_inbound_at > CSW_DURATION.ago
  end
end
