# Processes one stored Meta webhook event: delivery receipts + inbound messages.
# Controller stores raw payload fast and returns 200; this job does the work.
class WebhookProcessJob < ApplicationJob
  queue_as :webhooks
  retry_on StandardError, wait: :polynomially_longer, attempts: 5

  def perform(webhook_event_id)
    event = WebhookEvent.find(webhook_event_id)
    return if event.processed_at.present?

    unrouted = []
    Array(event.payload["entry"]).each do |entry|
      Array(entry["changes"]).each do |change|
        if change["field"] == "message_template_status_update"
          process_template_status(change["value"] || {})
          next
        end

        value = change["value"] || {}
        # Multi-tenant routing: Meta stamps every event with the receiving number.
        # No match → never guess a tenant; ack and record it instead (below).
        workspace = Workspace.find_by(phone_number_id: value.dig("metadata", "phone_number_id"))
        process_statuses(Array(value["statuses"]))
        if workspace
          process_inbound(workspace, value)
        elsif Array(value["messages"]).any?
          unrouted << value.dig("metadata", "phone_number_id").to_s.presence
        end
      end
    end

    # Unroutable inbounds are acked, not retried — retrying can't conjure the
    # workspace, and Meta would keep redelivering forever.
    error = "unroutable phone_number_id: #{unrouted.uniq.compact.join(', ')}" if unrouted.any?
    Rails.logger.warn("WebhookProcessJob: #{error} (event #{event.id})") if error
    event.update!(processed_at: Time.current, processing_error: error)
  rescue StandardError => e
    event&.update(processing_error: e.message)
    raise
  end

  private

  # Meta's template review verdicts: {event, message_template_id, reason}.
  # meta_template_id is Meta-globally unique, so the lookup is tenant-safe.
  def process_template_status(value)
    template = MessageTemplate.find_by(meta_template_id: value["message_template_id"].to_s) or return
    status = Whatsapp::Templates::StatusMap.local_for(value["event"]) or return

    template.update!(
      status:,
      rejected_reason: %w[rejected paused].include?(status) ? value["reason"].presence : nil
    )
  end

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

  def process_inbound(workspace, value)
    messages = Array(value["messages"])
    return if workspace.nil? || messages.empty?

    # Meta ships the sender's WhatsApp profile alongside the messages, keyed by wa_id.
    profiles = Array(value["contacts"]).index_by { |c| c["wa_id"].to_s.delete("^0-9") }

    messages.each do |im|
      wa_id = im["from"].to_s.delete("^0-9")
      next if wa_id.blank?

      # A live workspace must mirror Meta exactly. A simulated/demo inbound (injected
      # locally for demos) has no real conversation on Meta's side, so honouring it opens
      # a phantom 24h window — the agent then sends free-form text that Meta accepts but
      # never delivers (status stuck at "sent" forever). Ignore fabricated inbounds live.
      next if workspace.live? && Message.simulated_wa_id?(im["id"])

      # A reply may come from someone we never imported — provision the contact so the
      # conversation appears in the inbox instead of vanishing. Consent stays "unknown"
      # (they messaged us; that's not marketing opt-in), so campaigns still exclude them.
      contact = workspace.contacts.find_or_create_by!(wa_id:) do |c|
        c.name = profiles.dig(wa_id, "profile", "name").presence || "+#{wa_id}"
        c.opt_in_status = "unknown"
      end

      body = im.dig("text", "body") || "[non-text message]"

      # Idempotent: Meta retries webhooks and jobs retry — the unique wa_message_id index
      # would otherwise raise on a duplicate and wedge the retry loop.
      message = workspace.messages.find_or_create_by!(wa_message_id: im["id"]) do |m|
        m.contact = contact
        m.direction = "inbound"
        m.body = body
        m.status = "delivered"
      end
      next unless message.previously_new_record? # already processed this exact inbound

      contact.update!(last_inbound_at: Time.current)
      contact.opt_out! if body.match?(/\A\s*stop\s*\z/i) # honour STOP immediately
      AutoReplyJob.perform_later(message.id) if workspace.auto_reply_enabled?
    end
  end
end
