class Conversation < ApplicationRecord
  belongs_to :workspace
  # The line this thread lives on. Meta scopes the conversation — and its 24h
  # window — to the (business number, customer) pair, and so does this table.
  belongs_to :phone_number
  belongs_to :contact
  belongs_to :assigned_user, class_name: "User", optional: true
  has_many :conversation_notes, dependent: :destroy

  STATUSES = %w[open pending snoozed resolved].freeze

  validates :status, inclusion: { in: STATUSES }
  # The DB can't hold this one (a composite FK isn't representable in schema.rb):
  # a thread keyed to another tenant's line would route sends through the wrong
  # credentials, so the app mirror is the only guard. Never remove it.
  validate :phone_number_belongs_to_workspace

  # Single-number ergonomics: callers that don't say which line mean the
  # workspace's default one. Paths that know the line (webhooks) set it.
  # The window anchor seeds from the contact: with one line per workspace the
  # contact-level and thread-level anchors are the same clock, and a thread
  # opened after the customer's last inbound (e.g. a reaction with no thread
  # yet) must not start with its window shut. Revisit when threads can be
  # opened on a non-default line.
  before_validation :assign_single_number_defaults, on: :create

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
    contact.messages.where(phone_number_id:)
  end

  def unread_count
    cutoff = agent_read_at || Time.at(0)
    messages.inbound.where("created_at > ?", cutoff).count
  end

  # The 24h customer-service window is a property of THIS thread — Meta runs one
  # timer per (business number, customer) pair, so a contact-level flag would be
  # wrong the day a second number exists.
  def window_open?
    last_inbound_at.present? && last_inbound_at > Contact::CSW_DURATION.ago
  end

  # Same forward-only conditional UPDATE as the contact-level bookkeeping in
  # WebhookProcessJob#touch_window: jobs run concurrently and a retried old
  # event must never rewind the anchor past a newer inbound's timestamp.
  def self.touch_window(conversation_id, anchor)
    where(id: conversation_id)
      .where("last_inbound_at IS NULL OR last_inbound_at < ?", anchor)
      .update_all(last_inbound_at: anchor, updated_at: Time.current)
  end

  # Snoozed conversations wake up automatically when their timer passes.
  def effective_status
    return "open" if status == "snoozed" && snooze_until.present? && snooze_until <= Time.current

    status
  end

  private

  def assign_single_number_defaults
    default_line = workspace&.default_phone_number
    self.phone_number ||= default_line
    # Seed only on the default line: a thread opened on another line must not
    # inherit a window the customer earned elsewhere.
    self.last_inbound_at ||= contact&.last_inbound_at if phone_number == default_line
  end

  def phone_number_belongs_to_workspace
    return if phone_number.nil? || phone_number.workspace_id == workspace_id

    errors.add(:phone_number, "must belong to the conversation's workspace")
  end
end
