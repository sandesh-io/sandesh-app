class ConsentEvent < ApplicationRecord
  belongs_to :contact
  belongs_to :workspace

  EVENTS = %w[opted_in opted_out].freeze

  validates :event, inclusion: { in: EVENTS }

  scope :chronological, -> { order(created_at: :desc) }

  # Append-only: consent history is legal evidence and must never be edited or
  # deleted (except when its contact is removed). Block UPDATE at the model level.
  before_update { raise ActiveRecord::ReadOnlyRecord, "consent_events are append-only" }
end
