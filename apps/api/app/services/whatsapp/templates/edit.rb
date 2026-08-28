require "net/http"

module Whatsapp
  module Templates
    # Edits a template Meta already holds: POST /{template_id}.
    #
    # This is the ONLY way to fix a rejected template. Meta keeps the name
    # reserved after a rejection, so re-running Submit answers "Template name
    # already exists" (a 4xx, which Submit correctly records as another
    # rejection) — the customer's fix would look like a second refusal.
    #
    # Meta accepts edits only for APPROVED, REJECTED and PAUSED templates;
    # rejected and paused are unlimited, approved is capped at 1/24h and
    # 10/30 days. MessageTemplate::EDITABLE_STATUSES keeps us inside the
    # unlimited half — see the note there.
    #
    # The edit REPLACES every component, and the name and language are fixed
    # for the life of the template. Payload.build_edit therefore sends the
    # whole component set and never the name.
    class Edit
      class RetryableError < StandardError; end

      def self.call(template) = new(template).call

      def initialize(template)
        @template = template
        @credentials = template.workspace.credentials
      end

      def call
        if @template.meta_template_id.blank?
          return fail_terminal("This template was never submitted to Meta, so there is nothing to edit there.")
        end
        if %w[image video document].include?(@template.header_type)
          return fail_terminal("Media headers can't be submitted from Sandesh yet — edit this template in WhatsApp Manager, then press “Sync from Meta”.")
        end

        response = post_to_meta
        json = JSON.parse(response.body) rescue {}

        case response
        when Net::HTTPSuccess
          # Meta re-reviews the edit. The verdict lands on
          # message_template_status_update, or on TemplateStatusReconcileJob's
          # next pass — the row stays pending until then.
          @template.update!(status: "pending", rejected_reason: nil)
        when Net::HTTPClientError
          fail_terminal(json.dig("error", "error_user_msg") || json.dig("error", "message") || "Meta rejected the edit (HTTP #{response.code}).")
        else
          raise RetryableError, "Meta template edit failed with HTTP #{response.code}"
        end
      end

      private

      def post_to_meta
        uri = URI("https://graph.facebook.com/#{@credentials.graph_version}/#{@template.meta_template_id}")
        request = Net::HTTP::Post.new(uri)
        request["Authorization"] = "Bearer #{@credentials.access_token}"
        request["Content-Type"] = "application/json"
        request.body = Payload.build_edit(@template).to_json

        Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 20) { |http| http.request(request) }
      rescue Timeout::Error, SystemCallError, OpenSSL::SSL::SSLError => e
        raise RetryableError, "Network error editing template: #{e.class}"
      end

      def fail_terminal(reason)
        @template.update!(status: "rejected", rejected_reason: reason)
      end
    end
  end
end
