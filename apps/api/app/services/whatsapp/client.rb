require "net/http"

module Whatsapp
  # Cloud API client. `Whatsapp::Client.for(workspace)` returns the real client
  # or the mock, so callers never branch on mode themselves.
  class Client
    OPEN_TIMEOUT = 5
    READ_TIMEOUT = 15

    Result = Data.define(:ok, :wa_message_id, :error, :error_code) do
      def ok? = ok

      def retryable?
        return false if ok

        error_code.nil? || Whatsapp::Error::RETRYABLE.key?(error_code.to_i)
      end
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
    # Sends the full component set: a template approved with a variable header
    # or a dynamic URL button fails with 132000 unless every parameter slot is
    # filled, not just the body's.
    def send_template(contact:, template:, values:)
      components = []

      if template.header_type == "text" && template.header_text.to_s.match?(/\{\{\d\}\}/)
        components << { type: "header", parameters: header_parameters(template, values, contact) }
      end

      if template.variable_count.positive?
        components << { type: "body", parameters: body_parameters(template, values, contact) }
      end

      components += button_parameters(template, values, contact)

      post(
        "#{@credentials.phone_number_id}/messages",
        messaging_product: "whatsapp",
        to: contact.wa_id,
        type: "template",
        template: {
          name: template.name,
          language: { code: template.language },
          components: components.presence
        }.compact
      )
    end

    # Free-form text — only valid inside the 24-hour customer-service window.
    def send_text(contact:, body:)
      post("#{@credentials.phone_number_id}/messages",
           messaging_product: "whatsapp", to: contact.wa_id, type: "text", text: { body: })
    end

    # Blue ticks: tell Meta the customer's message has been read by an agent.
    def mark_read(wa_message_id)
      post("#{@credentials.phone_number_id}/messages",
           messaging_product: "whatsapp", status: "read", message_id: wa_message_id)
    end

    private

    # {{n}} anywhere in the template draws from the same campaign values list;
    # a blank {{1}} falls back to the contact's name (mirrors MessageTemplate#render).
    def value_for(index, values, contact)
      value = values[index].to_s
      index.zero? && value.empty? ? contact.name : value
    end

    def body_parameters(template, values, contact)
      Array.new(template.variable_count) { |i| { type: "text", text: value_for(i, values, contact) } }
    end

    def header_parameters(template, values, contact)
      template.header_text.scan(/\{\{(\d+)\}\}/).flatten.map do |n|
        { type: "text", text: value_for(n.to_i - 1, values, contact) }
      end
    end

    # Only URL buttons with a {{n}} placeholder take parameters; static buttons
    # are fully defined by the approved template.
    def button_parameters(template, values, contact)
      Array(template.buttons).each_with_index.filter_map do |button, index|
        next unless button["type"] == "url" && button["url"].to_s.match?(/\{\{\d\}\}/)

        placeholder = button["url"][/\{\{(\d+)\}\}/, 1].to_i
        {
          type: "button", sub_type: "url", index: index.to_s,
          parameters: [ { type: "text", text: value_for(placeholder - 1, values, contact) } ]
        }
      end
    end

    def post(path, payload)
      uri = URI("https://graph.facebook.com/#{@credentials.graph_version}/#{path}")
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
        Result.new(ok: true, wa_message_id: json.dig("messages", 0, "id"), error: nil, error_code: nil)
      else
        code = json.dig("error", "code")
        raw = json.dig("error", "message") || "HTTP #{response.code}"
        verdict = Whatsapp::Error.interpret(code, raw)
        Result.new(ok: false, wa_message_id: nil, error: verdict.copy, error_code: code)
      end
    rescue Timeout::Error, SystemCallError, OpenSSL::SSL::SSLError => e
      # error_code nil + ok false ⇒ retryable (transient network trouble).
      Result.new(ok: false, wa_message_id: nil, error: "Network error reaching WhatsApp: #{e.class}", error_code: nil)
    end
  end
end
