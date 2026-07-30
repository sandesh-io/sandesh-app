# Mock mode only: simulates what Meta's webhooks would do in live mode —
# delivered → (70%) read → (35%) inbound reply, with realistic delays, plus the
# customer-side reaction so it renders without a Meta account.
class MockLifecycleJob < ApplicationJob
  queue_as :default

  REACTIONS = %w[👍 ❤️ 😂 😮 🙏 🔥].freeze

  REPLIES = [
    "Great, tell me more!",
    "What's the price?",
    "Is this available near me?",
    "STOP",
    "Thank you!",
    "Which sizes do you have?"
  ].freeze

  def perform(message_id, stage = :delivered)
    message = Message.find_by(id: message_id)
    return if message.nil? || message.status == "failed"

    case stage
    when :delivered
      advance(message, "delivered", :delivered_count)
      self.class.set(wait: rand(3..9).seconds).perform_later(message_id, :read) if rand < 0.7
    when :read
      advance(message, "read", :read_count)
      self.class.set(wait: rand(2..6).seconds).perform_later(message_id, :reaction) if rand < 0.3
      self.class.set(wait: rand(3..10).seconds).perform_later(message_id, :reply) if rand < 0.35
    when :reaction
      simulate_reaction(message)
    when :reply
      simulate_reply(message)
    end
  end

  private

  # Only count what actually moved. advance_status! is forward-only, so a retry (or a
  # real receipt that already advanced the message) is a no-op — bumping regardless
  # would inflate the campaign funnel past its own total.
  def advance(message, status, counter)
    before = message.status
    message.advance_status!(status)
    bump(message, counter) unless message.status == before
  end

  def bump(message, counter)
    Campaign.update_counters(message.campaign_id, counter => 1) if message.campaign_id
  end

  # The customer reacts to something we sent. Idempotent by construction:
  # MessageReaction.set! replaces the one reaction that side is allowed to hold.
  def simulate_reaction(message)
    return if message.direction != "outbound"

    MessageReaction.set!(
      message:, actor: "contact", emoji: REACTIONS.sample,
      wa_message_id: "wamid.mock.reaction.#{message.id}"
    )
  end

  def simulate_reply(message)
    contact = message.contact
    body = REPLIES.sample
    # Deterministic id: a retry after a mid-method crash finds the reply it already
    # created instead of minting a duplicate (and double-bumping replied_count).
    inbound = contact.workspace.messages.create_or_find_by!(wa_message_id: "wamid.mock.reply.#{message.id}") do |m|
      m.contact = contact
      m.phone_number = message.phone_number # the reply lands on the line that sent
      m.direction = "inbound"
      m.body = body
      m.status = "delivered"
    end
    # Same forward-only bookkeeping as the live webhook path: the inbound opens
    # the contact's window and this thread's window.
    Contact.touch_window(contact.id, Time.current)
    convo_id = contact.conversations.where(phone_number_id: message.phone_number_id).pick(:id)
    Conversation.touch_window(convo_id, Time.current) if convo_id
    contact.opt_out!(source: "inbound_keyword") if Contact.opt_out_message?(inbound.body)
    return unless inbound.previously_new_record?

    bump(message, :replied_count)
    AutoReplyJob.perform_later(inbound.id) if contact.workspace.auto_reply_enabled?
  end
end
