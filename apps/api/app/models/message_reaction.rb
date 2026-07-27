class MessageReaction < ApplicationRecord
  belongs_to :workspace
  belongs_to :message
  belongs_to :user, optional: true

  ACTORS = %w[agent contact].freeze

  # Meta rejects a reaction whose target is older than 30 days, missing from the
  # thread, deleted, or itself a reaction (error 131009). We refuse the first case
  # up front rather than storing a reaction that will never be delivered.
  MAX_TARGET_AGE = 30.days

  validates :actor, inclusion: { in: ACTORS }
  validates :emoji, presence: true
  validates :user_id, presence: true, if: -> { actor == "agent" }
  validates :user_id, absence: true, if: -> { actor == "contact" }

  scope :by_agent, -> { where(actor: "agent") }
  scope :by_contact, -> { where(actor: "contact") }

  def self.target_too_old?(message)
    message.created_at < MAX_TARGET_AGE.ago
  end

  # One reaction per side per message: a new emoji replaces the old one, matching
  # what WhatsApp shows. Upsert rather than create — the unique index would raise
  # on the second tap, and a webhook retry must be a no-op, not a 500.
  def self.set!(message:, actor:, emoji:, user: nil, wa_message_id: nil)
    attempts = 0
    begin
      record = find_or_initialize_by(message_id: message.id, actor:)
      record.workspace_id = message.workspace_id
      record.user = user
      record.emoji = emoji
      record.wa_message_id = wa_message_id
      record.save!
      record
    rescue ActiveRecord::RecordNotUnique
      # Two agents tapped at once; the loser re-reads the winner's row and updates it.
      raise if (attempts += 1) > 1
      retry
    end
  end
end
