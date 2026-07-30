# Tells Meta the customer's latest message was read by an agent (blue ticks).
# Best-effort: a failure here costs a read receipt, never a message — so no
# retries beyond the default and failures are swallowed after logging.
class MarkReadJob < ApplicationJob
  queue_as :default

  def perform(message_id)
    message = Message.find_by(id: message_id)
    return if message.nil? || message.wa_message_id.blank?
    return if Message.simulated_wa_id?(message.wa_message_id) # no counterpart on Meta

    result = Whatsapp::Client.for(message.phone_number).mark_read(message.wa_message_id)
    Rails.logger.info("MarkReadJob: Meta declined read receipt for message #{message.id}: #{result.error}") unless result.ok?
  end
end
