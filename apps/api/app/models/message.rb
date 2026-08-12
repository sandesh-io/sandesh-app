class Message < ApplicationRecord
  belongs_to :workspace
  # The line this message travelled on — receipts, cost, and the thread it
  # belongs to all key on it.
  belongs_to :phone_number
  belongs_to :campaign, optional: true
  belongs_to :contact
  has_many :reactions, class_name: "MessageReaction", dependent: :destroy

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
  # App-level mirror of an invariant the DB can't hold (composite FK isn't
  # representable in schema.rb): a message on another tenant's line would send
  # through the wrong credentials.
  validate :phone_number_belongs_to_workspace

  scope :outbound, -> { where(direction: "outbound") }
  scope :inbound, -> { where(direction: "inbound") }

  # Single-number ergonomics: callers that don't say which line mean the
  # workspace's default one. Paths that know the line (webhooks) set it.
  before_validation :assign_default_phone_number, on: :create

  # Keep the shared-inbox conversation in step with every message, from any path
  # (webhook, mock, agent reply, auto-reply). Campaign bulk sends don't spawn a
  # thread until the customer engages — the inbox is for active conversations.
  after_create :touch_conversation

  # Realtime (docs/REALTIME.md). On the model rather than at the call sites
  # because every path that can put a message in front of an agent — webhook,
  # mock, agent reply, auto-reply — already funnels through here, and a missed
  # call site would be an inbox that silently stops updating for one of them.
  after_create_commit :broadcast_created
  after_update_commit :broadcast_status_change, if: :saved_change_to_status?

  # The one place a message is serialised for the inbox. Reactions ride along so
  # the thread renders in a single round trip.
  def inbox_json
    {
      id:, wa_message_id:, campaign_id:, contact_id:, direction:, body:,
      status:, error_message:, automated:, created_at:,
      reactions: reactions.map { |r| reaction_json(r) }
    }
  end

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

  def reaction_json(reaction)
    {
      id: reaction.id, emoji: reaction.emoji, actor: reaction.actor,
      user_id: reaction.user_id,
      by: reaction.actor == "contact" ? contact.name : reaction.user&.name,
      created_at: reaction.created_at
    }
  end

  def assign_default_phone_number
    self.phone_number ||= workspace&.default_phone_number
  end

  def inbox_conversation
    workspace.conversations.find_by(contact_id:, phone_number_id:)
  end

  # A campaign blast is not inbox activity: it spawns no thread until the
  # customer engages (touch_conversation), and announcing every one of tens of
  # thousands of sends would be a NOTIFY per recipient. Campaign progress has
  # its own screen. An INBOUND message keeps its broadcast even when it is
  # linked to a campaign — that is a customer talking, and it is exactly what
  # the inbox exists for.
  def broadcast_created
    return if campaign_id.present? && direction == "outbound"

    convo = inbox_conversation or return
    Inbox::Broadcast.message_created(self, convo)
  end

  # Receipts are the high-volume path: one campaign is three receipts per
  # recipient. Only conversation messages announce their status.
  def broadcast_status_change
    return if campaign_id.present?

    convo = inbox_conversation or return
    Inbox::Broadcast.message_status(self, convo)
  end

  def phone_number_belongs_to_workspace
    return if phone_number.nil? || phone_number.workspace_id == workspace_id

    errors.add(:phone_number, "must belong to the message's workspace")
  end

  def touch_conversation
    convo = workspace.conversations.find_by(contact_id:, phone_number_id:)
    if convo.nil?
      return if direction == "outbound" && campaign_id.present? # bulk send → no thread yet

      # create_or_find_by!: an inbound webhook and an agent opening the thread can
      # race the unique (phone_number_id, contact_id) index. It takes a savepoint,
      # so losing the race costs a find rather than the whole message insert.
      convo = workspace.conversations.create_or_find_by!(contact_id:, phone_number_id:) do |c|
        c.assigned_user_id = routed_owner_id
      end
    end

    if direction == "inbound"
      updates = { last_customer_at: created_at }
      updates[:status] = "open" if %w[resolved snoozed].include?(convo.status) # customer re-engaged
      updates[:snooze_until] = nil if convo.status == "snoozed"
      # Self-heal: threads opened while the inbox was shared (or left unowned by a
      # router failure) are invisible to members once it goes private. The next
      # inbound is the natural moment to place them.
      if convo.assigned_user_id.nil?
        owner = routed_owner_id
        updates[:assigned_user_id] = owner if owner
      end
      convo.update!(updates)
    else
      convo.update!(last_agent_at: created_at)
    end
  end

  # Routing runs inside this message's own transaction and, for inbound, inside
  # the webhook request. A raise here would roll the message back and hand Meta a
  # non-200 it retries aggressively — an unrouted thread is recoverable from the
  # needs-owner list, a dropped customer message is not.
  #
  # A personal line IS the routing decision: the customer chose to message this
  # member's number, so the thread is theirs — Inbox::Router isn't consulted and
  # inbox visibility doesn't matter. Purpose is checked, not just the assignee:
  # a line demoted back to shared must return to the router even if a stale
  # assignment survived. Falls through if the member was disabled (a black-hole
  # assignment is worse than the router's pick).
  def routed_owner_id
    line_owner = phone_number&.assigned_user if phone_number&.purpose == "personal"
    return line_owner.id if line_owner && !line_owner.disabled?
    return nil unless workspace.private_inbox?

    Inbox::Router.new(workspace).owner_for(contact_id)
  rescue StandardError => e
    Rails.logger.error("Inbox::Router failed (workspace=#{workspace_id} contact=#{contact_id}): #{e.class}: #{e.message}")
    nil
  end
end
