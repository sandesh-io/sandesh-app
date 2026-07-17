# Processes one stored Meta webhook event: delivery receipts + inbound messages.
# Controller stores raw payload fast and returns 200; this job does the work.
class WebhookProcessJob < ApplicationJob
  queue_as :webhooks
  retry_on StandardError, wait: :polynomially_longer, attempts: 5

  def perform(webhook_event_id)
    event = WebhookEvent.find(webhook_event_id)
    return if event.processed_at.present?

    Array(event.payload["entry"]).each do |entry|
      Array(entry["changes"]).each do |change|
        value = change["value"] || {}
        # Multi-tenant routing: Meta stamps every event with the receiving number.
        workspace = Workspace.find_by(phone_number_id: value.dig("metadata", "phone_number_id")) || Workspace.first
        process_statuses(Array(value["statuses"]))
        process_inbound(workspace, Array(value["messages"]))
      end
    end

    event.update!(processed_at: Time.current, processing_error: nil)
  rescue StandardError => e
    event&.update(processing_error: e.message)
    raise
  end

  private

  def process_statuses(statuses)
    statuses.each do |st|
      message = Message.find_by(wa_message_id: st["id"]) or next
      before = message.status
      message.advance_status!(st["status"])
      next if message.campaign_id.nil? || message.status == before

      case message.status
      when "delivered" then Campaign.update_counters(message.campaign_id, delivered_count: 1)
      when "read" then Campaign.update_counters(message.campaign_id, read_count: 1)
      when "failed" then Campaign.update_counters(message.campaign_id, failed_count: 1)
      end
    end
  end

  def process_inbound(workspace, messages)
    return if workspace.nil?

    messages.each do |im|
      contact = workspace.contacts.find_by(wa_id: im["from"]) or next
      body = im.dig("text", "body") || "[non-text message]"

      message = contact.workspace.messages.create!(
        contact:, direction: "inbound", body:, status: "delivered", wa_message_id: im["id"]
      )
      contact.update!(last_inbound_at: Time.current)
      contact.opt_out! if body.match?(/\A\s*stop\s*\z/i) # honour STOP immediately
      AutoReplyJob.perform_later(message.id) if workspace.auto_reply_enabled?
    end
  end
end
