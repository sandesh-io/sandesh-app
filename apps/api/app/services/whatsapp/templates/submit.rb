require "net/http"

module Whatsapp
  module Templates
    # Submits a template to Meta for review: POST /{waba_id}/message_templates.
    # 2xx → store the returned id, status pending (Meta reviews async; the
    # message_template_status_update webhook flips it later). 4xx → Meta refused
    # the submission itself: mark rejected with Meta's reason. Network errors and
    # 5xx raise so the enqueuing job retries.
    class Submit
      class RetryableError < StandardError; end

      def self.call(template) = new(template).call

      def initialize(template)
        @template = template
        @credentials = template.workspace.credentials
      end

      def call
        if @credentials.waba_id.blank?
          return fail_terminal("No WhatsApp Business Account ID configured — add your WABA ID in Settings.")
        end
        if %w[image video document].include?(@template.header_type)
          # Media headers need a sample uploaded via Meta's resumable upload API,
          # which we don't do yet. Be honest rather than letting Meta 400 cryptically.
          return fail_terminal("Media headers can't be submitted from Sandesh yet — create this template in WhatsApp Manager, then press “Sync from Meta”.")
        end

        response = post_to_meta
        json = JSON.parse(response.body) rescue {}

        case response
        when Net::HTTPSuccess
          @template.update!(
            meta_template_id: json["id"].to_s,
            status: StatusMap.local_for(json["status"]) || "pending",
            rejected_reason: nil
          )
        when Net::HTTPClientError
          fail_terminal(json.dig("error", "error_user_msg") || json.dig("error", "message") || "Meta rejected the submission (HTTP #{response.code}).")
        else
          raise RetryableError, "Meta template submission failed with HTTP #{response.code}"
        end
      end

      private

      def post_to_meta
        uri = URI("https://graph.facebook.com/#{@credentials.graph_version}/#{@credentials.waba_id}/message_templates")
        request = Net::HTTP::Post.new(uri)
        request["Authorization"] = "Bearer #{@credentials.access_token}"
        request["Content-Type"] = "application/json"
        request.body = Payload.build(@template).to_json

        Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 20) { |http| http.request(request) }
      rescue Timeout::Error, SystemCallError, OpenSSL::SSL::SSLError => e
        raise RetryableError, "Network error submitting template: #{e.class}"
      end

      def fail_terminal(reason)
        @template.update!(status: "rejected", rejected_reason: reason)
      end
    end
  end
end
