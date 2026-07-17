module V1
  class ConversationsController < ApplicationController
    def index
      contact_ids = current_workspace.messages.distinct.pluck(:contact_id)
      conversations = Contact.where(id: contact_ids).includes(:messages).map do |contact|
        last = contact.messages.max_by(&:created_at)
        {
          contact_id: contact.id, name: contact.name, wa_id: contact.wa_id,
          opt_in_status: contact.opt_in_status, window_open: contact.window_open?,
          last_message_at: last&.created_at, last_message: last&.body
        }
      end
      render json: conversations.sort_by { |c| c[:last_message_at] }.reverse
    end

    def show
      contact = current_workspace.contacts.find(params[:id])
      render json: {
        contact: contact.as_json.merge(window_open: contact.window_open?),
        messages: contact.messages.order(:created_at)
      }
    end

    # Free-form reply — Cloud API allows it only inside the open 24h window.
    def reply
      contact = current_workspace.contacts.find(params[:id])
      unless contact.window_open?
        return render json: { error: "24-hour window is closed. Send an approved template via a campaign instead." },
                      status: :unprocessable_entity
      end

      body = params[:body].to_s.strip
      return render json: { error: "Message can't be empty." }, status: :unprocessable_entity if body.empty?

      result = Whatsapp::Client.for(current_workspace).send_text(contact:, body:)
      message = current_workspace.messages.create!(
        contact:, direction: "outbound", body:,
        status: result.ok? ? "sent" : "failed",
        wa_message_id: result.wa_message_id, error_message: result.error
      )

      render json: message, status: result.ok? ? :created : :bad_gateway
    end

    # POST /v1/conversations/:id/send_template — message ONE contact outside the 24h
    # window, the only compliant way: an approved template, to an opted-in contact.
    def send_template
      contact = current_workspace.contacts.find(params[:id])
      unless contact.opt_in_status == "opted_in"
        return render json: { error: "This contact hasn't opted in — record consent first." }, status: :unprocessable_entity
      end

      template = current_workspace.message_templates.approved.find_by(id: params[:message_template_id])
      return render json: { error: "Pick an approved template." }, status: :unprocessable_entity if template.nil?

      values = Array(params[:variable_values]).map(&:to_s)
      if (missing = missing_variables(template, values)).any?
        return render json: { error: "Fill in template variable#{'s' if missing.many?} #{missing.join(', ')} — Meta rejects empty parameters." },
                      status: :unprocessable_entity
      end
      result = Whatsapp::Client.for(current_workspace).send_template(contact:, template:, values:)

      message = current_workspace.messages.create!(
        contact:, direction: "outbound",
        body: template.render(values, contact.name),
        status: result.ok? ? "sent" : "failed",
        wa_message_id: result.wa_message_id, error_message: result.error
      )
      MockLifecycleJob.perform_later(message.id) if result.ok? && !current_workspace.live?

      render json: message, status: result.ok? ? :created : :bad_gateway
    end

    private

    # {{1}} may be blank (falls back to the contact's name); all others must be filled.
    def missing_variables(template, values)
      (1...template.variable_count).select { |i| values[i].to_s.strip.empty? }.map { |i| "{{#{i + 1}}}" }
    end
  end
end
