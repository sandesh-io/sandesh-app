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
        if template.variable_count.positive?
          body[:example] = { body_text: [ body_samples(template) ] }
        end
        components << body

        components << { type: "FOOTER", text: template.footer_text } if template.footer_text.present?

        buttons = Array(template.buttons).map { |b| button_for(b) }
        components << { type: "BUTTONS", buttons: } if buttons.any?

        components
      end

      # Meta wants one example value per {{n}}. Prefer the stored sample values,
      # fall back to the variable labels, then a generic placeholder.
      def self.body_samples(template)
        Array.new(template.variable_count) do |i|
          template.sample_values[i].presence || template.variables[i].presence || "Sample #{i + 1}"
        end
      end

      def self.button_for(button)
        case button["type"]
        when "url" then { type: "URL", text: button["text"], url: button["url"] }
        when "phone" then { type: "PHONE_NUMBER", text: button["text"], phone_number: button["phone"] }
        else { type: "QUICK_REPLY", text: button["text"] }
        end
      end
    end
  end
end
