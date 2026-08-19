require "rails_helper"

RSpec.describe "Meta webhooks" do
  describe "GET /webhooks/whatsapp (verify handshake)" do
    it "echoes the challenge for the right token" do
      get "/webhooks/whatsapp",
          params: { "hub.mode" => "subscribe", "hub.verify_token" => "sandesh-dev", "hub.challenge" => "abc123" }
      expect(response).to have_http_status(:ok)
      expect(response.body).to eq("abc123")
    end

    it "rejects a wrong token" do
      get "/webhooks/whatsapp", params: { "hub.mode" => "subscribe", "hub.verify_token" => "wrong" }
      expect(response).to have_http_status(:forbidden)
    end
  end

  describe "POST /webhooks/whatsapp" do
    let!(:workspace) { create(:workspace, phone_number_id: "PN1") }
    let!(:contact) { create(:contact, workspace:, wa_id: "614555000111") }

    let(:payload) do
      { entry: [ { changes: [ { value: {
        metadata: { phone_number_id: "PN1" },
        messages: [ { id: "wamid.X", from: "614555000111", text: { body: "STOP" } } ]
      } } ] } ] }
    end

    def deliver(body, headers: {})
      post "/webhooks/whatsapp", params: body, headers: { "CONTENT_TYPE" => "application/json" }.merge(headers)
    end

    it "stores the event once, processes inbound + honours STOP" do
      expect { deliver(payload.to_json) }.to change(WebhookEvent, :count).by(1)
      expect(response).to have_http_status(:ok)

      perform_enqueued_jobs
      expect(contact.reload.opt_in_status).to eq("opted_out")
      expect(contact.messages.inbound.sole.body).to eq("STOP")

      # duplicate delivery → no new event
      expect { deliver(payload.to_json) }.not_to change(WebhookEvent, :count)
    end

    describe "signature verification" do
      let(:secret) { "meta-app-secret" }
      let(:body) { payload.to_json }
      let(:signature) { "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', secret, body)}" }

      it "accepts a correctly signed payload" do
        with_env("WHATSAPP_APP_SECRET" => secret) do
          expect { deliver(body, headers: { "X-Hub-Signature-256" => signature }) }
            .to change(WebhookEvent, :count).by(1)
          expect(response).to have_http_status(:ok)
        end
      end

      it "403s a tampered body (a forged STOP never lands)" do
        tampered = body.sub("STOP", "STOP.")
        with_env("WHATSAPP_APP_SECRET" => secret) do
          expect { deliver(tampered, headers: { "X-Hub-Signature-256" => signature }) }
            .not_to change(WebhookEvent, :count)
          expect(response).to have_http_status(:forbidden)
        end
        expect(contact.reload.opt_in_status).to eq("opted_in")
      end

      it "403s a missing signature when a secret is configured" do
        with_env("WHATSAPP_APP_SECRET" => secret) do
          expect { deliver(body) }.not_to change(WebhookEvent, :count)
          expect(response).to have_http_status(:forbidden)
        end
      end

      # Regression: production spent a day 403ing every delivery Meta made.
      # Both env names had been pointed at a NEW Meta app's secret, while the
      # WABA's webhook subscription still lived on the old app — so Meta signed
      # with a secret the server didn't hold and every receipt was dropped in
      # silence. Verification now accepts any configured app secret.
      it "accepts a payload signed with META_APP_SECRET when WHATSAPP_APP_SECRET holds another app's" do
        with_env("META_APP_SECRET" => "other-app-secret", "WHATSAPP_APP_SECRET" => secret) do
          expect { deliver(body, headers: { "X-Hub-Signature-256" => signature }) }
            .to change(WebhookEvent, :count).by(1)
          expect(response).to have_http_status(:ok)
        end
      end

      it "accepts a payload signed with WHATSAPP_APP_SECRET when META_APP_SECRET holds another app's" do
        other = "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', 'other-app-secret', body)}"
        with_env("META_APP_SECRET" => "other-app-secret", "WHATSAPP_APP_SECRET" => secret) do
          expect { deliver(body, headers: { "X-Hub-Signature-256" => other }) }
            .to change(WebhookEvent, :count).by(1)
          expect(response).to have_http_status(:ok)
        end
      end

      # Accepting a LIST must not become accepting anything: a signature under a
      # secret nobody configured is still a forgery.
      it "403s a payload signed with a secret that is configured nowhere" do
        forged = "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', 'attacker-secret', body)}"
        with_env("META_APP_SECRET" => "other-app-secret", "WHATSAPP_APP_SECRET" => secret) do
          expect { deliver(body, headers: { "X-Hub-Signature-256" => forged }) }
            .not_to change(WebhookEvent, :count)
          expect(response).to have_http_status(:forbidden)
        end
      end

      it "still accepts unsigned payloads when no secret is configured (dev/test)" do
        expect { deliver(body) }.to change(WebhookEvent, :count).by(1)
        expect(response).to have_http_status(:ok)
      end

      it "fails closed in production when no secret is configured" do
        allow(Rails.env).to receive(:production?).and_return(true)
        expect { deliver(body) }.not_to change(WebhookEvent, :count)
        expect(response).to have_http_status(:forbidden)
      end
    end
  end
end
