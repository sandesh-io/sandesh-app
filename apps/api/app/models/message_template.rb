class MessageTemplate < ApplicationRecord
  belongs_to :workspace
  has_many :campaigns, dependent: :restrict_with_error

  CATEGORIES = %w[MARKETING UTILITY AUTHENTICATION].freeze
  STATUSES = %w[draft pending approved rejected paused].freeze
  NAME_FORMAT = /\A[a-z0-9_]+\z/

  validates :name, presence: true,
                   format: { with: NAME_FORMAT, message: "must be lowercase_snake (Meta's format)" },
                   uniqueness: { scope: %i[workspace_id language] }
  validates :language, presence: true
  validates :category, inclusion: { in: CATEGORIES }
  validates :status, inclusion: { in: STATUSES }
  validates :body, presence: true
  validate :marketing_body_includes_opt_out

  scope :approved, -> { where(status: "approved") }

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
  def marketing_body_includes_opt_out
    return unless category == "MARKETING" && body.present?
    return if body.match?(/stop|unsubscribe|opt.?out/i)

    errors.add(:body, "marketing templates must include an opt-out line (e.g. “Reply STOP to opt out”)")
  end
end
