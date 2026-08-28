require "net/http"

module Meta
  # Graph API transport for the onboarding path (Embedded Signup, token
  # exchange, WABA lookup, number registration).
  #
  # Separate from Whatsapp::Client on purpose: that one speaks the /messages
  # endpoint, returns a wa_message_id, and maps send-failure codes through
  # Whatsapp::Error. Nothing here sends a message — these are account-management
  # calls whose failures are connection problems, not delivery problems.
  class Graph
    DEFAULT_VERSION = "v25.0"

    Result = Data.define(:ok, :body, :error, :error_code) do
      def ok? = ok
      def [](key) = body[key]
    end

    class << self
      # Sandesh's own Meta app.
      def app_id = ENV["META_APP_ID"].presence
      def version = ENV.fetch("WHATSAPP_GRAPH_VERSION", DEFAULT_VERSION)

      # Every app secret configured, in preference order, deduped. Steady state
      # is one Meta app and therefore one value — both env names pointing at the
      # same secret.
      #
      # It is a list because the two things a secret is used for can live on
      # DIFFERENT apps while a migration between apps is in flight: outbound
      # Graph calls and the Embedded Signup signed_request use the app whose id
      # is in META_APP_ID, but the WhatsApp webhook is signed by whichever app
      # holds the WABA's `subscribed_apps` subscription. Verifying against one
      # secret only means the other half silently rejects everything — a 403 per
      # event, no error, nothing in the DB. Verification tries them all; anything
      # that spends a secret (token exchange, app token) still uses exactly one.
      def app_secrets
        [ ENV["META_APP_SECRET"].presence, ENV["WHATSAPP_APP_SECRET"].presence ].compact.uniq
      end

      # The secret belonging to META_APP_ID — the one to SPEND. Never use this
      # to verify an inbound signature; use app_secrets.
      def app_secret = app_secrets.first

      # Embedded Signup needs BOTH halves: the app id goes to the browser, the
      # secret never leaves the server. Missing either means the real flow
      # cannot run and the simulated one is the only option.
      def configured? = app_id.present? && app_secret.present?

      # The app access token, for endpoints that authenticate the app rather
      # than a user (debug_token). Never send this to the browser.
      def app_token = "#{app_id}|#{app_secret}"

      # `version:` overrides the app-wide Graph version for ONE call. Only worth
      # reaching for when the endpoint's answer is itself version-scoped —
      # /{app-id}/subscriptions returns only the webhook fields that existed in
      # the version you ask at, so reading it at the send version hides every
      # field Meta introduced since.
      def get(path, params = {}, token: nil, version: nil) = new(token:, version:).get(path, params)
      def post(path, params = {}, token: nil, version: nil) = new(token:, version:).post(path, params)
      def delete(path, params = {}, token: nil, version: nil) = new(token:, version:).delete(path, params)
    end

    def initialize(token: nil, version: nil)
      @token = token
      @version = version
    end

    def get(path, params = {})
      uri = build_uri(path)
      uri.query = URI.encode_www_form(params) if params.any?
      request(Net::HTTP::Get.new(uri), uri)
    end

    def post(path, params = {})
      uri = build_uri(path)
      req = Net::HTTP::Post.new(uri)
      req["Content-Type"] = "application/json"
      req.body = params.to_json
      request(req, uri)
    end

    # Graph takes DELETE parameters in the query string, not a body — the one
    # caller today is `DELETE /{waba-id}/subscribed_apps`, which takes none.
    def delete(path, params = {})
      uri = build_uri(path)
      uri.query = URI.encode_www_form(params) if params.any?
      request(Net::HTTP::Delete.new(uri), uri)
    end

    private

    def build_uri(path) = URI("https://graph.facebook.com/#{@version || self.class.version}/#{path.delete_prefix('/')}")

    def request(req, uri)
      req["Authorization"] = "Bearer #{@token}" if @token
      res = Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 15) do |http|
        http.request(req)
      end
      body = JSON.parse(res.body) rescue {}
      return Result.new(ok: true, body:, error: nil, error_code: nil) if res.is_a?(Net::HTTPSuccess)

      Result.new(ok: false, body:, error: body.dig("error", "message").presence || "HTTP #{res.code}",
                 error_code: body.dig("error", "code"))
    rescue Timeout::Error, SystemCallError, OpenSSL::SSL::SSLError => e
      # Deliberately does not leak the URL: query strings on this path carry
      # the app secret and the one-time Embedded Signup code.
      Result.new(ok: false, body: {}, error: "Network error reaching Meta: #{e.class}", error_code: nil)
    end
  end
end
