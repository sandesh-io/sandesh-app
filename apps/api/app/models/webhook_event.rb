class WebhookEvent < ApplicationRecord
  # Stamped by WebhookProcessJob for observability only. Routing authority
  # still belongs to the phone number and fails closed; this link exists so
  # "which tenant's webhooks are lagging" is answerable.
  belongs_to :waba, optional: true

  validates :dedupe_key, presence: true, uniqueness: true
  validates :payload, presence: true

  scope :unprocessed, -> { where(processed_at: nil) }
  # Chained, not `where.not(event_at: nil, processed_at: nil)` — that form
  # negates the whole conjunction (NOT (a IS NULL AND b IS NULL)) and lets
  # half-anchored rows through.
  scope :measurable, -> { where.not(event_at: nil).where.not(processed_at: nil) }

  # Seconds between the thing happening on Meta's clock and this row being
  # finished on ours. Nil when either anchor is missing — an unmeasured event
  # must not read as a fast one.
  def lag_seconds
    return nil if event_at.blank? || processed_at.blank?

    (processed_at - event_at).round
  end

  # Idempotent ingest: Meta retries webhooks aggressively; duplicates are expected.
  # Returns nil when the event was already recorded.
  def self.ingest!(dedupe_key:, payload:)
    create!(dedupe_key:, payload:)
  rescue ActiveRecord::RecordNotUnique
    nil
  end
end
