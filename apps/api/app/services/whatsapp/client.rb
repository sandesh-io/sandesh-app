require "net/http"

module Whatsapp
  # Cloud API client. `Whatsapp::Client.for(phone_number)` returns the real
  # client or the mock, so callers never branch on mode themselves. Sends go out
  # on a specific line — Meta scopes the message endpoint, the 24h window, and
  # quality rating to the phone number, not the account.
  class Client
    OPEN_TIMEOUT = 5
    READ_TIMEOUT = 15
    # Meta's "access token expired or invalid" — the connection is dead, not the
    # message. See Whatsapp::Error::TERMINAL.
    TOKEN_INVALID = 190

    # `retryable` is decided at the point of failure rather than derived from
    # the code alone, because the same code means different things depending on
    # how it arrived: an unmapped code inside a 500 is Meta's problem and worth
    # another attempt, while the identical code inside a 400 is ours and never
    # will be.
    Result = Data.define(:ok, :wa_message_id, :error, :error_code, :retryable) do
      def ok? = ok
      def retryable? = !ok && retryable
    end

    # Gated per LINE, not per workspace (see PhoneNumber#live?): the token is
    # WABA-scoped, so whether a send is real is a property of the line's own
    # credentials. Gating on Workspace#live? mocked a live second-WABA line as
    # soon as the primary WABA's token was cleared.
    #
    # Anything that stands in for Meta's receipts (MockLifecycleJob) must ask the
    # same question about the same line — a real send with a simulated lifecycle
    # invents delivered/read events Meta never sent.
    def self.for(phone_number)
      phone_number.live? ? new(phone_number) : MockClient.new(phone_number)
    end

    def initialize(phone_number)
      @phone_number = phone_number
      @workspace = phone_number.workspace
      @credentials = Whatsapp::Credentials.for(@workspace, phone_number:)
    end

    # Approved template message — the only way to open a marketing conversation.
    # Sends the full component set: a template approved with a variable header
    # or a dynamic URL button fails with 132000 unless every parameter slot is
    # filled, not just the body's.
    def send_template(contact:, template:, values:)
      components = if template.authentication?
        authentication_components(template, values, contact)
      else
        standard_components(template, values, contact)
      end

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

    # Emoji reaction on a message the customer sent us.
    #
    # Meta: the target must be under 30 days old, must exist in the thread, must not
    # be deleted, and must not itself be a reaction — otherwise the send is accepted
    # and then fails with a 131009 messages webhook. Reactions only ever get a `sent`
    # status back; there is no delivered/read receipt for them.
    #
    # Removal: the docs specify the empty-emoji form for the equivalent On-Premises
    # call and Meta's own samples use it here, but the Cloud API reference does not
    # state it outright — so `remove_reaction` is best-effort and the local record is
    # dropped either way (see V1::MessagesController#unreact).
    def send_reaction(contact:, wa_message_id:, emoji:)
      post("#{@credentials.phone_number_id}/messages",
           messaging_product: "whatsapp", recipient_type: "individual", to: contact.wa_id,
           type: "reaction", reaction: { message_id: wa_message_id, emoji: emoji.to_s })
    end

    def remove_reaction(contact:, wa_message_id:)
      send_reaction(contact:, wa_message_id:, emoji: "")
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

    def standard_components(template, values, contact)
      components = []

      if template.header_type == "text" && template.header_text.to_s.match?(/\{\{\d\}\}/)
        components << { type: "header", parameters: header_parameters(template, values, contact) }
      end

      if template.body_variable_count.positive?
        components << { type: "body", parameters: body_parameters(template, values, contact) }
      end

      components + button_parameters(template, values, contact)
    end

    # Authentication templates are shaped by Meta, not by the customer (see
    # Templates::Payload): no header, the one-time code as the single body
    # parameter, and the SAME code repeated as the OTP button's parameter.
    # Meta fails the send with 132000 when that button parameter is missing,
    # even though the template is approved — the local buttons array is
    # whatever Import happened to read back and is not what gets sent.
    def authentication_components(template, values, contact)
      code = value_for(0, values, contact)

      [
        { type: "body", parameters: [ { type: "text", text: code } ] },
        { type: "button", sub_type: "url", index: "0", parameters: [ { type: "text", text: code } ] }
      ]
    end

    def body_parameters(template, values, contact)
      Array.new(template.body_variable_count) { |i| { type: "text", text: value_for(i, values, contact) } }
    end

    def header_parameters(template, values, contact)
      template.header_text.scan(/\{\{(\d+)\}\}/).flatten.map do |n|
        { type: "text", text: value_for(n.to_i - 1, values, contact) }
      end
    end

    # Only URL buttons ending in {{1}} take parameters; static buttons are fully
    # defined by the approved template. The value comes from the slot
    # MessageTemplate assigns the button (after the body's), not from the digit
    # in the URL — inside a button Meta always numbers the variable {{1}}, so the
    # placeholder says nothing about which campaign value belongs there.
    #
    # No contact-name fallback here, unlike the body: an empty slot must stay
    # empty rather than quietly append a customer's name to a tracking URL.
    def button_parameters(template, values, contact)
      Array(template.buttons).each_with_index.filter_map do |_button, index|
        slot = template.url_variable_index_at(index)
        next unless slot

        {
          type: "button", sub_type: "url", index: index.to_s,
          parameters: [ { type: "text", text: values[slot - 1].to_s } ]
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
        Result.new(ok: true, wa_message_id: json.dig("messages", 0, "id"), error: nil, error_code: nil, retryable: false)
      else
        code = json.dig("error", "code")
        raw = json.dig("error", "message") || "HTTP #{response.code}"
        verdict = Whatsapp::Error.interpret(code, raw)
        flag_connection_lost(verdict.copy) if code.to_i == TOKEN_INVALID
        Result.new(ok: false, wa_message_id: nil, error: verdict.copy, error_code: code,
                   retryable: verdict.retryable? || transient_server_error?(response, code))
      end
    rescue Timeout::Error, SystemCallError, OpenSSL::SSL::SSLError => e
      Result.new(ok: false, wa_message_id: nil, error: "Network error reaching WhatsApp: #{e.class}",
                 error_code: nil, retryable: true)
    end

    # A 5xx is Meta failing to answer, not Meta's answer. Without this an
    # unmapped code arriving inside a 502 is treated as a considered verdict
    # and the send is abandoned on the first try.
    #
    # A documented-terminal code still wins: Meta occasionally returns one with
    # a 500, and "this number is not on WhatsApp" does not become true again
    # because the response envelope said 500.
    def transient_server_error?(response, code)
      response.code.to_i >= 500 && !Whatsapp::Error.terminal?(code)
    end

    # Meta publishes no expiry for a business integration system user token and
    # documents no revocation mechanics (docs/TECH_PROVIDER.md), so a rejected
    # send IS the expiry signal. Surfacing it here means the owner sees
    # "Connection lost" instead of watching campaigns fail one message at a time.
    #
    # Never raises: a bookkeeping failure must not turn a reportable send error
    # into a crashed job that Meta's own retries then duplicate.
    #
    # Recorded against the account that actually lost the token — this line's
    # WABA, which Connections::Status maps to the row that owns its status. Asked
    # of the workspace, a second WABA's outage was recorded on the wrong row AND
    # swallowed entirely whenever the primary was already lost.
    def flag_connection_lost(reason)
      waba = @phone_number.waba
      return if Connections::Status.lost?(@workspace, waba:)

      Connections::Status.lost!(@workspace, reason, waba:)
      Notification.broadcast(workspace: @workspace, kind: "system",
                             title: "WhatsApp connection lost",
                             body: "#{reason} Messages won't send until you reconnect.",
                             link: "/settings")
    rescue StandardError => e
      Rails.logger.error("Whatsapp::Client: couldn't flag connection loss for workspace #{@workspace.id}: #{e.class}")
    end
  end
end
