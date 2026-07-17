# Mock mode only: simulates what Meta's webhooks would do in live mode —
# delivered → (70%) read → (35%) inbound reply, with realistic delays.
class MockLifecycleJob < ApplicationJob
  queue_as :default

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
      message.advance_status!("delivered")
      bump(message, :delivered_count)
      self.class.set(wait: rand(3..9).seconds).perform_later(message_id, :read) if rand < 0.7
    when :read
      message.advance_status!("read")
      bump(message, :read_count)
      self.class.set(wait: rand(3..10).seconds).perform_later(message_id, :reply) if rand < 0.35
    when :reply
      simulate_reply(message)
    end
  end

  private

  def bump(message, counter)
    Campaign.update_counters(message.campaign_id, counter => 1) if message.campaign_id
  end

  def simulate_reply(message)
    contact = message.contact
    body = REPLIES.sample
    inbound = contact.workspace.messages.create!(
      contact:, direction: "inbound", body:, status: "delivered",
      wa_message_id: "wamid.mock.#{SecureRandom.hex(8)}"
    )
    contact.update!(last_inbound_at: Time.current)
    contact.opt_out! if body == "STOP"
    bump(message, :replied_count)
    AutoReplyJob.perform_later(inbound.id) if contact.workspace.auto_reply_enabled?
  end
end
