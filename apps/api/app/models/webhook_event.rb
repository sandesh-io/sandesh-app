class WebhookEvent < ApplicationRecord
  validates :dedupe_key, presence: true, uniqueness: true
  validates :payload, presence: true

  scope :unprocessed, -> { where(processed_at: nil) }

  # Idempotent ingest: Meta retries webhooks aggressively; duplicates are expected.
  # Returns nil when the event was already recorded.
  def self.ingest!(dedupe_key:, payload:)
    create!(dedupe_key:, payload:)
  rescue ActiveRecord::RecordNotUnique
    nil
  end
end
