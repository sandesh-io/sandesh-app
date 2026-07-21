require "net/http"

module Whatsapp
  # Cloud API client. `Whatsapp::Client.for(workspace)` returns the real client
  # or the mock, so callers never branch on mode themselves.
  class Client
    OPEN_TIMEOUT = 5
    READ_TIMEOUT = 15

    Result = Data.define(:ok, :wa_message_id, :error) do
      def ok? = ok
    end

    # `live?` is derived from credential presence (see Workspace#live?), so this
    # can no longer silently mock a workspace that believes it is live.
    def self.for(workspace)
      workspace.live? ? new(workspace) : MockClient.new(workspace)
    end

    def initialize(workspace)
      @workspace = workspace
      @credentials = workspace.credentials
    end

    # Approved template message — the only way to open a marketing conversation.
    def send_template(contact:, template:, values:)
      components =
        if template.variable_count.positive?
          [ {
            type: "body",
            parameters: Array.new(template.variable_count) do |i|
              value = values[i].to_s
              { type: "text", text: i.zero? && value.empty? ? contact.name : value }
            end
          } ]
        end

      post(
        messaging_product: "whatsapp",
        to: contact.wa_id,
        type: "template",
        template: { name: template.name, language: { code: template.language }, components: components }.compact
      )
    end

    # Free-form text — only valid inside the 24-hour customer-service window.
    def send_text(contact:, body:)
      post(messaging_product: "whatsapp", to: contact.wa_id, type: "text", text: { body: })
    end

    private

    def post(payload)
      uri = URI("https://graph.facebook.com/#{@credentials.graph_version}/#{@credentials.phone_number_id}/messages")
      request = Net::HTTP::Post.new(uri)
      request["Authorization"] = "Bearer #{@credentials.access_token}"
      request["Content-Type"] = "application/json"
      request.body = payload.to_json

      response = Net::HTTP.start(
        uri.hostname, uri.port,
        use_ssl: true, open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT
      ) { |http| http.request(request) }
      json = JSON.parse(response.body) rescue {}

      if response.is_a?(Net::HTTPSuccess)
        Result.new(ok: true, wa_message_id: json.dig("messages", 0, "id"), error: nil)
      else
        Result.new(ok: false, wa_message_id: nil, error: json.dig("error", "message") || "HTTP #{response.code}")
      end
    rescue Timeout::Error, SystemCallError, OpenSSL::SSL::SSLError => e
      Result.new(ok: false, wa_message_id: nil, error: "Network error reaching WhatsApp: #{e.class}")
    end
  end
end
