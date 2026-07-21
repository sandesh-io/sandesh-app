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
      return head :forbidden unless signature_ok?

      payload = JSON.parse(request.raw_post)
      key = Digest::SHA256.hexdigest(request.raw_post)
      event = WebhookEvent.ingest!(dedupe_key: key, payload:)
      WebhookProcessJob.perform_later(event.id) if event
      render json: { received: true }
    rescue JSON::ParserError
      head :bad_request
    end

    private

    # Inbound events mutate consent records (STOP → opt-out), so authenticity is
    # not optional where it counts:
    # - App secret configured → the signature must verify. Never log body or secret.
    # - No secret in production → fail closed. A live deployment accepting
    #   unsigned webhooks would let anyone forge opt-outs.
    # - No secret in dev/test → allow, warn once (mock demos have no Meta app).
    def signature_ok?
      secret = ENV["WHATSAPP_APP_SECRET"].presence

      if secret
        Whatsapp::Signature.valid?(request.raw_post, request.headers[Whatsapp::Signature::HEADER], secret)
      elsif Rails.env.production?
        Rails.logger.error("Rejected webhook: WHATSAPP_APP_SECRET is not set — unsigned webhooks are not accepted in production.")
        false
      else
        unless self.class.warned_unsigned
          self.class.warned_unsigned = true
          Rails.logger.warn("WHATSAPP_APP_SECRET not set — webhook signatures are NOT verified (dev/test only).")
        end
        true
      end
    end

    class << self
      attr_accessor :warned_unsigned
    end
  end
end
