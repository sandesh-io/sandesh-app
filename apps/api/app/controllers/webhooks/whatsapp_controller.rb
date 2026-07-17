module Webhooks
  # Meta webhook endpoint. GET = subscription handshake; POST = events.
  # POST stores the raw payload (idempotent) and returns 200 immediately —
  # Meta retries non-200s aggressively, so no inline processing here.
  class WhatsappController < ActionController::API
    def verify
      if params["hub.mode"] == "subscribe" &&
         ActiveSupport::SecurityUtils.secure_compare(
           params["hub.verify_token"].to_s, ENV.fetch("WHATSAPP_VERIFY_TOKEN", "sandesh-dev")
         )
        render plain: params["hub.challenge"]
      else
        head :forbidden
      end
    end

    def receive
      payload = JSON.parse(request.raw_post)
      key = Digest::SHA256.hexdigest(request.raw_post)
      event = WebhookEvent.ingest!(dedupe_key: key, payload:)
      WebhookProcessJob.perform_later(event.id) if event
      render json: { received: true }
    rescue JSON::ParserError
      head :bad_request
    end
  end
end
