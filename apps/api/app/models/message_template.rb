class MessageTemplate < ApplicationRecord
  belongs_to :workspace
  has_many :campaigns, dependent: :restrict_with_error

  CATEGORIES = %w[MARKETING UTILITY AUTHENTICATION].freeze
  STATUSES = %w[draft pending approved rejected paused].freeze
  HEADER_TYPES = %w[none text image video document].freeze
  BUTTON_TYPES = %w[quick_reply url phone].freeze
  NAME_FORMAT = /\A[a-z0-9_]+\z/

  # Meta component limits
  BODY_MAX = 1024
  HEADER_TEXT_MAX = 60
  FOOTER_MAX = 60
  BUTTON_TEXT_MAX = 25
  MAX_BUTTONS = 10

  validates :name, presence: true,
                   format: { with: NAME_FORMAT, message: "must be lowercase_snake (Meta's format)" },
                   uniqueness: { scope: %i[workspace_id language] }
  validates :language, presence: true
  validates :category, inclusion: { in: CATEGORIES }
  validates :status, inclusion: { in: STATUSES }
  validates :header_type, inclusion: { in: HEADER_TYPES }
  validates :body, presence: true, length: { maximum: BODY_MAX }
  validates :header_text, length: { maximum: HEADER_TEXT_MAX }, allow_blank: true
  validates :footer_text, length: { maximum: FOOTER_MAX }, allow_blank: true
  validate :marketing_body_includes_opt_out
  validate :buttons_are_valid
  # Mirrors the DB CHECK: a platform takedown always carries its reason.
  validates :blocked_reason, presence: true, if: -> { blocked_at.present? }

  scope :approved, -> { where(status: "approved") }

  # Operator policy take-down (admin console). Distinct from Meta's status.
  def blocked?
    blocked_at.present?
  end

  def block!(reason)
    update!(blocked_at: blocked_at || Time.current, blocked_reason: reason)
  end

  def unblock!
    update!(blocked_at: nil, blocked_reason: nil)
  end

  def variable_count
    body.scan(/\{\{(\d+)\}\}/).flatten.map(&:to_i).max.to_i
  end

  # Substitute {{n}} placeholders; blank {{1}} falls back to the contact's name.
  def render(values, contact_name)
    body.gsub(/\{\{(\d+)\}\}/) do
      idx = Regexp.last_match(1).to_i - 1
      value = values[idx].to_s
      idx.zero? && value.empty? ? contact_name : value
    end
  end

  private

  # Meta rejects most marketing templates without an opt-out line, and
  # AU Spam Act / UK PECR require a working unsubscribe anyway.
  # Meta accepts the opt-out in the body, the footer, or a Stop quick-reply button.
  OPT_OUT = /stop|unsubscribe|opt.?out/i

  def marketing_body_includes_opt_out
    return unless category == "MARKETING" && body.present?
    return if body.match?(OPT_OUT) || footer_text.to_s.match?(OPT_OUT)
    return if Array(buttons).any? { |b| b["type"] == "quick_reply" && b["text"].to_s.match?(OPT_OUT) }

    errors.add(:base, "marketing templates need an opt-out — add “Reply STOP to opt out” to the body or footer, or a Stop button")
  end

  def buttons_are_valid
    list = Array(buttons)
    errors.add(:buttons, "can have at most #{MAX_BUTTONS}") if list.size > MAX_BUTTONS
    list.each_with_index do |b, i|
      type = b["type"]
      errors.add(:buttons, "button #{i + 1} has an invalid type") unless BUTTON_TYPES.include?(type)
      errors.add(:buttons, "button #{i + 1} needs a label ≤ #{BUTTON_TEXT_MAX} chars") if b["text"].to_s.strip.empty? || b["text"].to_s.length > BUTTON_TEXT_MAX
      errors.add(:buttons, "button #{i + 1} (URL) needs a link") if type == "url" && b["url"].to_s.strip.empty?
      errors.add(:buttons, "button #{i + 1} (Call) needs a phone number") if type == "phone" && b["phone"].to_s.strip.empty?
    end
  end
end
