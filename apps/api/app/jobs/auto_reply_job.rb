# Generates and sends a bot reply to one inbound message.
# Triggered from WebhookProcessJob (live) and MockLifecycleJob (mock) after an
# inbound message is stored. The inbound message opened the 24h window, so the
# free-form reply is compliant AND free on Meta's side.
class AutoReplyJob < ApplicationJob
  queue_as :default
  retry_on StandardError, wait: :polynomially_longer, attempts: 2

  def perform(inbound_message_id)
    inbound = Message.find_by(id: inbound_message_id)
    return if inbound.nil? || inbound.direction != "inbound"

    workspace = inbound.workspace
    contact = inbound.contact
    return unless workspace.auto_reply_enabled?
    return if contact.opt_in_status == "opted_out" # STOP already processed — stay silent
    return if Contact.opt_out_message?(inbound.body) # never chat back to an unsubscribe
    # Don't reply twice to the same inbound (retry safety)
    return if contact.messages.outbound.where(automated: true).where("created_at > ?", inbound.created_at).exists?

    reply = Ai::Responder.new(workspace).call(contact:, inbound_body: inbound.body)
    return if reply.blank? # no rule + no LLM answer → leave it for a human

    # Reply on the line the customer wrote to — that's where their window is open.
    result = Whatsapp::Client.for(inbound.phone_number).send_text(contact:, body: reply)
    workspace.messages.create!(
      contact:, phone_number: inbound.phone_number,
      direction: "outbound", body: reply, automated: true,
      status: result.ok? ? "sent" : "failed",
      wa_message_id: result.wa_message_id, error_message: result.error
    )
  end
end
