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

  # Realtime (docs/REALTIME.md). Only the columns that change what another
  # agent's list or header shows. Deliberately NOT last_customer_at /
  # last_agent_at: those move with every message, which already broadcasts its
  # own event, and announcing both would double every inbound.
  #
  # Conversation.touch_window is an update_all and fires no callbacks — right,
  # not an oversight: the 24h window is a send gate, not a list change.
  BROADCAST_ATTRIBUTES = %w[assigned_user_id status snooze_until agent_read_at].freeze

  after_create_commit :broadcast_created
  after_update_commit :broadcast_updated, if: -> { saved_changes.keys.intersect?(BROADCAST_ATTRIBUTES) }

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

  def broadcast_created
    Inbox::Broadcast.conversation_updated(self)
  end

  # Reassignment is the one change whose event has to reach a stream the thread
  # no longer belongs to: on a private inbox the new streams exclude the member
  # who just lost it, and their list would keep a row they can no longer open.
  def broadcast_updated
    previous_assignee = saved_change_to_assigned_user_id&.first
    Inbox::Broadcast.conversation_updated(self, also_notify: previous_assignee)
  end

  def assign_single_number_defaults
    self.phone_number ||= workspace&.default_phone_number
    # Seed the window from the contact ONLY while the workspace is
    # single-number — exactly then the contact-level anchor IS this line's
    # anchor (covers a thread opened after a reaction-only window). With more
    # lines the contact anchor may carry another line's window; inheriting it
    # would unlock free-form where Meta's timer never started (131047).
    if last_inbound_at.nil? && workspace && !workspace.phone_numbers.where.not(id: phone_number_id).exists?
      self.last_inbound_at = contact&.last_inbound_at
    end
  end

  def phone_number_belongs_to_workspace
    return if phone_number.nil? || phone_number.workspace_id == workspace_id

    errors.add(:phone_number, "must belong to the conversation's workspace")
  end
end
