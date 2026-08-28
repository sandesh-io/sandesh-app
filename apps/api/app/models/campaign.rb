class Campaign < ApplicationRecord
  belongs_to :workspace
  belongs_to :message_template
  # Pinned at dispatch: the line this blast leaves from (Campaigns::Dispatcher).
  belongs_to :phone_number, optional: true
  has_many :messages, dependent: :nullify

  STATUSES = %w[draft scheduled sending paused completed failed canceled].freeze
  ACTIVE_STATUSES = %w[scheduled sending paused].freeze

  validates :name, presence: true
  validates :status, inclusion: { in: STATUSES }
  # A draft is a saved intention, not a send. The template it points at can be
  # in review, or can have been paused by Meta after the draft was written —
  # refusing to SAVE that would strand the customer's work on a decision that
  # is Meta's to reverse. The gate that matters runs at launch
  # (V1::CampaignsController#send_blocker), where it can still stop a send.
  validate :template_must_be_approved, on: :create, unless: :draft?

  scope :due, -> { where(status: "scheduled").where(scheduled_at: ..Time.current) }

  before_validation :snapshot_category, on: :create
  after_update_commit :notify_completion, if: -> { saved_change_to_status? && status == "completed" }

  # Audience = opted-in contacts only, matching ANY selected tag (or all opted-in
  # when no tags), minus anyone carrying an excluded tag. Never widen past
  # opted_in — consent is the product.
  def audience
    tags = effective_audience_tags
    scope = workspace.contacts.opted_in
    scope = scope.where("tags && ARRAY[?]::varchar[]", tags) if tags.any?
    scope = scope.where.not("tags && ARRAY[?]::varchar[]", exclude_tags) if exclude_tags.present?
    scope
  end

  def draft? = status == "draft"

  def counts
    {
      total: total_count, sent: sent_count, delivered: delivered_count,
      read: read_count, failed: failed_count, replied: replied_count
    }
  end

  # Estimated cost in integer USD cents, priced per-recipient by their market so a
  # mixed AU/UK/NP audience is costed correctly. Rounds the total up to the cent.
  def estimate_cost_cents
    category = message_template&.category || "MARKETING"
    micros = audience.pluck(:wa_id).sum do |wa_id|
      MessageRate.price_micros_for(category:, market: MessageRate.market_for(wa_id))
    end
    (micros / 10_000.0).ceil # micros → cents, round up
  end

  def scheduled_for_future?
    scheduled_at.present? && scheduled_at > Time.current
  end

  private

  def effective_audience_tags
    tags = audience_tags.presence || []
    tags |= [ audience_tag ] if audience_tag.present? # back-compat with single-tag campaigns
    tags.compact_blank
  end

  def snapshot_category
    self.template_category ||= message_template&.category
  end

  def notify_completion
    Notification.broadcast(
      workspace:,
      kind: "campaign_completed",
      title: "Campaign “#{name}” finished",
      body: "#{sent_count} sent · #{delivered_count} delivered · #{failed_count} failed",
      link: "/campaigns/#{id}"
    )
  end

  def template_must_be_approved
    return if message_template.nil? || message_template.status == "approved"

    errors.add(:message_template, "must be approved by Meta before sending")
  end
end
