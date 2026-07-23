class Message < ApplicationRecord
  belongs_to :workspace
  belongs_to :campaign, optional: true
  belongs_to :contact

  DIRECTIONS = %w[outbound inbound].freeze
  STATUSES = %w[queued sent delivered read failed].freeze
  STATUS_ORDER = { "queued" => 0, "sent" => 1, "delivered" => 2, "read" => 3 }.freeze

  # A send failure can only be true before the message landed. Meta still emits late
  # or duplicate `failed` receipts (webhook retries, out-of-order delivery), and
  # honouring one after delivered/read walks the status backwards AND double-counts
  # the campaign funnel — the same message billed as delivered and as failed.
  FAILURE_BLOCKED_AFTER = %w[delivered read].freeze

  # Demo/mock tooling stamps its ids with these markers (MockClient outbound,
  # injected inbound webhooks). A real Meta wa_message_id never carries them, so a
  # live workspace can use this to tell a genuine event from a simulated one.
  SIMULATED_WA_ID = /\Awamid\.(sim|mock)\./i

  def self.simulated_wa_id?(id)
    id.to_s.match?(SIMULATED_WA_ID)
  end

  validates :direction, inclusion: { in: DIRECTIONS }
  validates :status, inclusion: { in: STATUSES }
  validates :body, presence: true

  scope :outbound, -> { where(direction: "outbound") }
  scope :inbound, -> { where(direction: "inbound") }

  # Keep the shared-inbox conversation in step with every message, from any path
  # (webhook, mock, agent reply, auto-reply). Campaign bulk sends don't spawn a
  # thread until the customer engages — the inbox is for active conversations.
  after_create :touch_conversation

  # Receipts can arrive out of order — only ever move status forward.
  def advance_status!(new_status)
    return if new_status == status

    if new_status == "failed"
      return if FAILURE_BLOCKED_AFTER.include?(status)

      update!(status: "failed")
    elsif STATUS_ORDER.fetch(new_status, -1) > STATUS_ORDER.fetch(status, 99)
      update!(status: new_status)
    end
  end

  private

  def touch_conversation
    convo = workspace.conversations.find_by(contact_id:)
    if convo.nil?
      return if direction == "outbound" && campaign_id.present? # bulk send → no thread yet
      convo = workspace.conversations.create!(contact_id:)
    end

    if direction == "inbound"
      updates = { last_customer_at: created_at }
      updates[:status] = "open" if %w[resolved snoozed].include?(convo.status) # customer re-engaged
      updates[:snooze_until] = nil if convo.status == "snoozed"
      convo.update!(updates)
    else
      convo.update!(last_agent_at: created_at)
    end
  end
end
