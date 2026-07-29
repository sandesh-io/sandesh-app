class Conversation < ApplicationRecord
  belongs_to :workspace
  belongs_to :contact
  belongs_to :assigned_user, class_name: "User", optional: true
  has_many :conversation_notes, dependent: :destroy

  STATUSES = %w[open pending snoozed resolved].freeze

  validates :status, inclusion: { in: STATUSES }

  scope :assigned_to, ->(user_id) { where(assigned_user_id: user_id) }
  scope :unassigned, -> { where(assigned_user_id: nil) }
  # Sort: newest activity first (last inbound, else last outbound, else created).
  scope :by_activity, -> { order(Arel.sql("COALESCE(last_customer_at, last_agent_at, created_at) DESC")) }

  # Row-level counterpart to ApplicationController#visible_conversations, for the
  # paths that reach a conversation sideways (a message id, a contact id) instead
  # of through the conversations scope.
  def visible_to?(user)
    return true unless workspace.private_inbox?

    user.owner? || assigned_user_id == user.id
  end

  def messages
    contact.messages
  end

  def unread_count
    cutoff = agent_read_at || Time.at(0)
    contact.messages.inbound.where("created_at > ?", cutoff).count
  end

  def window_open?
    contact.window_open?
  end

  # Snoozed conversations wake up automatically when their timer passes.
  def effective_status
    return "open" if status == "snoozed" && snooze_until.present? && snooze_until <= Time.current

    status
  end
end
