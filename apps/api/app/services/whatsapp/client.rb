require "net/http"

module Whatsapp
  # Cloud API client. `Whatsapp::Client.for(workspace)` returns the real client
  # or the mock, so callers never branch on mode themselves.
  class Client
    GRAPH_VERSION = ENV.fetch("WHATSAPP_GRAPH_VERSION", "v25.0")

    Result = Data.define(:ok, :wa_message_id, :error) do
      def ok? = ok
    end

    def self.for(workspace)
      workspace.live? && ENV["WHATSAPP_TOKEN"].present? ? new(workspace) : MockClient.new(workspace)
    end

    def initialize(workspace)
      @workspace = workspace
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
      uri = URI("https://graph.facebook.com/#{GRAPH_VERSION}/#{@workspace.phone_number_id}/messages")
      response = Net::HTTP.post(
        uri,
        payload.to_json,
        "Authorization" => "Bearer #{ENV.fetch('WHATSAPP_TOKEN')}",
        "Content-Type" => "application/json"
      )
      json = JSON.parse(response.body) rescue {}

      if response.is_a?(Net::HTTPSuccess)
        Result.new(ok: true, wa_message_id: json.dig("messages", 0, "id"), error: nil)
      else
        Result.new(ok: false, wa_message_id: nil, error: json.dig("error", "message") || "HTTP #{response.code}")
      end
    end
  end
end
