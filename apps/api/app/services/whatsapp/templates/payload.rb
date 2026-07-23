module Whatsapp
  module Templates
    # Builds the Meta template-creation payload from a MessageTemplate.
    # POST /{waba_id}/message_templates expects name/language/category plus a
    # components array; every {{n}} placeholder must ship an `example` block or
    # Meta rejects the submission before review.
    module Payload
      BUTTON_TYPES = { "quick_reply" => "QUICK_REPLY", "url" => "URL", "phone" => "PHONE_NUMBER" }.freeze

      def self.build(template)
        {
          name: template.name,
          language: template.language,
          category: template.category,
          components: components_for(template)
        }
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
