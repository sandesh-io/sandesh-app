require "net/http"

module V1
  # POST /v1/connection/verify — live round-trip to the Graph API so the UI can
  # tell an expired token apart from a working one before a campaign fails.
  class ConnectionController < ApplicationController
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
        ws.update!(updates)
        render json: { ok: true, phone: json["display_phone_number"], name: json["verified_name"], quality_rating: json["quality_rating"] }
      else
        detail = json.dig("error", "message") || "HTTP #{res.code}"
        expired = detail.match?(/expired|invalid|OAuth/i)
        render json: { ok: false, detail:, token_expired: expired }
      end
    rescue Timeout::Error, SystemCallError, OpenSSL::SSL::SSLError => e
      render json: { ok: false, detail: "Network error reaching WhatsApp: #{e.class}" }
    end
  end
end
