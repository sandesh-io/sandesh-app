module Whatsapp
  module Templates
    # Builds the Meta template-creation payload from a MessageTemplate.
    # POST /{waba_id}/message_templates expects name/language/category plus a
    # components array; every {{n}} placeholder must ship an `example` block or
    # Meta rejects the submission before review.
    module Payload
      BUTTON_TYPES = { "quick_reply" => "QUICK_REPLY", "url" => "URL", "phone" => "PHONE_NUMBER" }.freeze

      # Authentication templates are Meta's copy, not ours. The API refuses any
      # custom text in the header, body or footer of an AUTHENTICATION template
      # and writes the wording itself, in every language it approves. What we
      # send is the SHAPE: a body that opts into the security line, a footer
      # that declares the expiry, and exactly one OTP button.
      #
      # The local `body` is not thrown away — it stays the preview copy the
      # builder and the campaign screen render, and it is where variable_count
      # reads the code slot from. It just never reaches Meta.
      AUTH_CODE_EXPIRATION_MINUTES = 10
      AUTH_OTP_BUTTON_TEXT = "Copy code".freeze
      # Meta drops an undelivered authentication message rather than sitting on
      # it: a passcode that arrives after it expires is worse than none.
      AUTH_SEND_TTL_SECONDS = 600

      def self.build(template)
        base = { name: template.name, language: template.language, category: template.category }

        if template.category == "AUTHENTICATION"
          base.merge(message_send_ttl_seconds: AUTH_SEND_TTL_SECONDS, components: authentication_components)
        else
          base.merge(components: components_for(template))
        end
      end

      # The edit endpoint (POST /{template_id}) takes a different shape from
      # the create: it replaces ALL components at once, and it will not accept
      # `name` or `language` — both are fixed for the life of a template at
      # Meta. Category and the send TTL are editable, so they stay.
      def self.build_edit(template)
        build(template).except(:name, :language)
      end

      # COPY_CODE only. ONE_TAP and ZERO_TAP additionally need the customer's
      # Android package name and signing-key hash; Sandesh has nowhere to hold
      # those, and a wrong one fails Meta's review rather than erroring at us.
      def self.authentication_components
        [
          { type: "BODY", add_security_recommendation: true },
          { type: "FOOTER", code_expiration_minutes: AUTH_CODE_EXPIRATION_MINUTES },
          { type: "BUTTONS", buttons: [ { type: "OTP", otp_type: "COPY_CODE", text: AUTH_OTP_BUTTON_TEXT } ] }
        ]
      end

      def self.components_for(template)
        components = []

        if template.header_type == "text" && template.header_text.present?
          header = { type: "HEADER", format: "TEXT", text: template.header_text }
          if template.header_text.match?(/\{\{\d\}\}/)
            header[:example] = { header_text: [ "Sample" ] }
          end
          components << header
        end

        body = { type: "BODY", text: template.body }
        if template.body_variable_count.positive?
          body[:example] = { body_text: [ body_samples(template) ] }
        end
        components << body

        components << { type: "FOOTER", text: template.footer_text } if template.footer_text.present?

        buttons = Array(template.buttons).each_with_index.map { |b, i| button_for(b, template, i) }
        components << { type: "BUTTONS", buttons: } if buttons.any?

        components
      end

      # Meta wants one example value per {{n}} IN THE BODY. The link-suffix slots
      # that sit after them belong to the button component and are examplified
      # there — sending them here makes the counts disagree and Meta 400s.
      def self.body_samples(template)
        Array.new(template.body_variable_count) do |i|
          template.sample_values[i].presence || template.variables[i].presence || "Sample #{i + 1}"
        end
      end

      # A URL button whose link ends in {{1}} must ship its own `example`: one
      # fully-formed URL with the suffix filled in. Without it Meta rejects the
      # submission before a human reviewer ever sees the template.
      def self.button_for(button, template = nil, position = nil)
        case button["type"]
        when "url"
          payload = { type: "URL", text: button["text"], url: button["url"] }
          slot = template && position && template.url_variable_index_at(position)
          payload[:example] = [ button["url"].to_s.sub("{{1}}", url_sample(template, slot)) ] if slot
          payload
        when "phone" then { type: "PHONE_NUMBER", text: button["text"], phone_number: button["phone"] }
        else { type: "QUICK_REPLY", text: button["text"] }
        end
      end

      # The example has to stay a usable URL, so the variable label ("Track order
      # suffix") is no fallback here the way it is for body text — spaces would
      # make the example itself invalid.
      def self.url_sample(template, slot)
        sample = template.sample_values[slot - 1].to_s.strip.gsub(/\s+/, "")
        sample.presence || "sample"
      end
    end
  end
end
