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
    # - App secret configured → the signature must verify against one of them
    #   (Meta::Graph.app_secrets). Never log body or secret.
    # - No secret in production → fail closed. A live deployment accepting
    #   unsigned webhooks would let anyone forge opt-outs.
    # - No secret in dev/test → allow, warn once (mock demos have no Meta app).
    #
    # A mismatch is logged, not silent. Meta gives no feedback on a rejected
    # delivery beyond retrying, so a wrong secret looks exactly like Meta having
    # stopped sending: receipts quietly stop applying and nothing says why.
    def signature_ok?
      secrets = Meta::Graph.app_secrets

      if secrets.any?
        ok = Whatsapp::Signature.valid?(request.raw_post, request.headers[Whatsapp::Signature::HEADER], secrets)
        unless ok
          Rails.logger.warn(
            "Rejected webhook: X-Hub-Signature-256 #{request.headers[Whatsapp::Signature::HEADER].present? ? 'did not match any of the ' + secrets.size.to_s + ' configured app secret(s)' : 'header missing'}. " \
            "If Meta is delivering, the WABA's webhook subscription belongs to a Meta app whose secret is not configured here."
          )
        end
        ok
      elsif Rails.env.production?
        Rails.logger.error("Rejected webhook: no Meta app secret is set (META_APP_SECRET / WHATSAPP_APP_SECRET) — unsigned webhooks are not accepted in production.")
        false
      else
        unless self.class.warned_unsigned
          self.class.warned_unsigned = true
          Rails.logger.warn("No Meta app secret set — webhook signatures are NOT verified (dev/test only).")
        end
        true
      end
    end

    class << self
      attr_accessor :warned_unsigned
    end
  end
end
