require "net/http"

module V1
  # POST /v1/connection/verify — live round-trip to the Graph API so the UI can
  # tell an expired token apart from a working one before a campaign fails.
  class ConnectionController < ApplicationController
    def verify
      ws = current_workspace
      if !ws.live? || ENV["WHATSAPP_TOKEN"].blank? || ws.phone_number_id.blank?
        return render json: { ok: false, detail: "Mock mode — no Meta connection to verify." }
      end

      uri = URI("https://graph.facebook.com/#{Whatsapp::Client::GRAPH_VERSION}/#{ws.phone_number_id}?fields=display_phone_number,verified_name,quality_rating")
      req = Net::HTTP::Get.new(uri)
      req["Authorization"] = "Bearer #{ENV.fetch('WHATSAPP_TOKEN')}"
      res = Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) { |http| http.request(req) }
      json = JSON.parse(res.body) rescue {}

      if res.is_a?(Net::HTTPSuccess)
        ws.update!(quality_rating: json["quality_rating"]) if Workspace::QUALITY_RATINGS.include?(json["quality_rating"])
        render json: { ok: true, phone: json["display_phone_number"], name: json["verified_name"], quality_rating: json["quality_rating"] }
      else
        detail = json.dig("error", "message") || "HTTP #{res.code}"
        expired = detail.match?(/expired|invalid|OAuth/i)
        render json: { ok: false, detail:, token_expired: expired }
      end
    end
  end
end
