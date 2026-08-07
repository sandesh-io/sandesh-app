module V1
  # The workspace's link to the WhatsApp Business Platform: how it gets made
  # (Embedded Signup), and how the UI checks it still works.
  class ConnectionController < ApplicationController
    before_action :require_owner!, only: %i[embedded_signup simulate disconnect]

    # GET /v1/connection — what the onboarding gate and the connection card
    # need, without pulling the whole Settings payload.
    def show
      render json: Connections::Serializer.call(current_workspace)
    end

    # POST /v1/connection/embedded_signup — step 7 of onboarding: the browser
    # finished Embedded Signup and hands back Meta's one-time code plus the ids
    # it was told. None of it is trusted; Meta::EmbeddedSignup re-derives what
    # this token actually grants before a single column is written.
    def embedded_signup
      result = Meta::EmbeddedSignup.call(
        workspace: current_workspace,
        code: params[:code],
        waba_id: params[:waba_id],
        phone_number_id: params[:phone_number_id]
      )
      render_connection(result)
    end

    # POST /v1/connection/simulate — a connection with no Meta account behind
    # it. Available only while this server cannot run the real flow.
    def simulate
      unless Meta::MockEmbeddedSignup.available?
        return render json: { error: "This server is connected to Meta — use Connect WhatsApp." }, status: :unprocessable_entity
      end

      render_connection(Meta::MockEmbeddedSignup.call(workspace: current_workspace))
    end

    # POST /v1/connection/verify — the "Check connection" button. One live round
    # trip, and the same definition of a connection loss the daily probe uses
    # (Connections::Verify → Whatsapp::ConnectionHealth.token_failure?).
    def verify
      result = Connections::Verify.call(current_workspace)

      if result.ok?
        render json: { ok: true, phone: result.phone, name: result.name, quality_rating: result.quality_rating }
      else
        render json: { ok: false, detail: result.detail, token_expired: result.token_expired }
      end
    end

    # DELETE /v1/connection — "Disconnect WhatsApp". Owner-only and deliberate:
    # Meta stops delivering webhooks, the token is cleared, and every contact,
    # thread and template stays exactly where it is.
    def disconnect
      result = Connections::Disconnect.call(current_workspace)
      unless result.ok?
        return render json: { error: result.error }.merge(Connections::Serializer.call(current_workspace.reload)),
                      status: :unprocessable_entity
      end

      render json: Connections::Serializer.call(current_workspace.reload)
                     .merge(meta_unsubscribed: result.meta_unsubscribed)
    end

    private

    def render_connection(result)
      ws = current_workspace.reload
      if result.ok?
        render json: Connections::Serializer.call(ws)
      else
        render json: { error: result.error }.merge(Connections::Serializer.call(ws)), status: :unprocessable_entity
      end
    end
  end
end
