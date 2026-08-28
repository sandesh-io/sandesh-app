require "net/http"

module Whatsapp
  module Templates
    # Deletes a template at Meta: DELETE /{waba_id}/message_templates.
    #
    # Always by `hsm_id` (plus `name`, which Meta requires alongside it). The
    # name-only form deletes EVERY language version of that template, and
    # Sandesh stores one row per (name, language) — a customer deleting the
    # English copy would silently lose the Nepali one.
    #
    # Synchronous, unlike Submit and Edit, and deliberately so: the local row
    # must not disappear unless Meta actually let go of the name. Delete
    # locally on a failed Meta call and the name stays reserved up there, so
    # re-creating it comes back as "Template name already exists" with nothing
    # on screen to explain why.
    class Destroy
      class NetworkError < StandardError; end

      Result = Data.define(:ok, :error) do
        def self.ok = new(ok: true, error: nil)
        def self.failed(error) = new(ok: false, error:)
      end

      def self.call(template) = new(template).call

      def initialize(template)
        @template = template
        @credentials = template.workspace.credentials
      end

      # Templates that never reached Meta (drafts, and rows we refused locally
      # before submitting) have nothing to delete remotely — the local destroy
      # is the whole operation.
      def call
        return Result.ok if @template.meta_template_id.blank?
        return Result.failed("No WhatsApp Business Account ID configured — reconnect in Settings.") if @credentials.waba_id.blank?

        response = delete_at_meta
        json = JSON.parse(response.body) rescue {}

        case response
        when Net::HTTPSuccess
          Result.ok
        when Net::HTTPClientError
          # 404 means Meta has already lost it (deleted in WhatsApp Manager, or
          # a double-click). The goal state is reached, so let the local row go.
          return Result.ok if response.code.to_i == 404

          Result.failed(json.dig("error", "error_user_msg") || json.dig("error", "message") || "Meta refused the deletion (HTTP #{response.code}).")
        else
          Result.failed("WhatsApp Business Platform didn't respond (HTTP #{response.code}) — try again in a moment.")
        end
      rescue NetworkError => e
        Result.failed(e.message)
      end

      private

      def delete_at_meta
        uri = URI("https://graph.facebook.com/#{@credentials.graph_version}/#{@credentials.waba_id}/message_templates")
        uri.query = URI.encode_www_form(hsm_id: @template.meta_template_id, name: @template.name)
        request = Net::HTTP::Delete.new(uri)
        request["Authorization"] = "Bearer #{@credentials.access_token}"

        Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 20) { |http| http.request(request) }
      rescue Timeout::Error, SystemCallError, OpenSSL::SSL::SSLError => e
        raise NetworkError, "Network error reaching Meta (#{e.class}) — the template was left in place."
      end
    end
  end
end
