require "net/http"

module V1
  # The workspace's link to the WhatsApp Business Platform: how it gets made
  # (Embedded Signup), and how the UI checks it still works.
  class ConnectionController < ApplicationController
    before_action :require_owner!, only: %i[embedded_signup simulate]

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

    def verify
      ws = current_workspace
      creds = ws.credentials
      unless creds.configured?
        return render json: { ok: false, detail: "Not connected — add your WhatsApp credentials first." }
      end

      uri = URI("https://graph.facebook.com/#{creds.graph_version}/#{creds.phone_number_id}?fields=display_phone_number,verified_name,quality_rating")
      req = Net::HTTP::Get.new(uri)
      req["Authorization"] = "Bearer #{creds.access_token}"
      res = Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) { |http| http.request(req) }
      json = JSON.parse(res.body) rescue {}

      if res.is_a?(Net::HTTPSuccess)
        updates = { business_phone_number: json["display_phone_number"], token_verified_at: Time.current }.compact
        updates[:quality_rating] = json["quality_rating"] if Workspace::QUALITY_RATINGS.include?(json["quality_rating"])
        # A successful round trip is proof the connection recovered — this is the
        # button someone presses after reconnecting, so it has to clear the alarm.
        if ws.connection_status == "connection_lost"
          updates[:connection_status] = "connected"
          updates[:connection_error] = nil
        end
        ws.update!(updates)
        render json: { ok: true, phone: json["display_phone_number"], name: json["verified_name"], quality_rating: json["quality_rating"] }
      else
        detail = json.dig("error", "message") || "HTTP #{res.code}"
        expired = detail.match?(/expired|invalid|OAuth/i)
        ws.connection_lost!(detail) if expired
        render json: { ok: false, detail:, token_expired: expired }
      end
    rescue Timeout::Error, SystemCallError, OpenSSL::SSL::SSLError => e
      render json: { ok: false, detail: "Network error reaching WhatsApp: #{e.class}" }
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
