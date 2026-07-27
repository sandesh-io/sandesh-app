module V1
  class ConversationsController < ApplicationController
    # GET /v1/conversations?filter=all|mine|unassigned|open|resolved&q=
    def index
      scope = current_workspace.conversations.includes(:contact, :assigned_user)
      scope = apply_filter(scope, params[:filter])
      if params[:q].present?
        ids = current_workspace.contacts.where("name ILIKE :q OR wa_id ILIKE :q", q: "%#{params[:q]}%").select(:id)
        scope = scope.where(contact_id: ids)
      end

      render json: {
        conversations: scope.by_activity.limit(200).map { |c| summary(c) },
        counts: filter_counts
      }
    end

    # POST /v1/conversations  body: { contact_id }
    # Opens (or reuses) the thread for a contact. Contacts who have never messaged in
    # have no conversation row yet, so "Message this person" needs a way to start one.
    def create
      contact = current_workspace.contacts.find(params[:contact_id])
      # create_or_find_by!: two simultaneous "Message this person" clicks race the
      # unique (workspace_id, contact_id) index — this absorbs the collision.
      convo = current_workspace.conversations.create_or_find_by!(contact_id: contact.id)
      render json: detail(convo), status: convo.previously_new_record? ? :created : :ok
    end

    def show
      convo = find_convo
      render json: {
        conversation: detail(convo),
        contact: contact_context(convo.contact),
        messages: convo.messages.includes(reactions: :user).order(:created_at).map(&:inbox_json),
        notes: convo.conversation_notes.includes(:user).order(:created_at)
                     .map { |n| n.as_json(only: %i[id body created_at]).merge(author: n.user.name) }
      }
    end

    # Free-form reply — Cloud API allows it only inside the open 24h window.
    def reply
      convo = find_convo
      contact = convo.contact
      unless contact.window_open?
        return render json: { error: "24-hour window is closed. Send an approved template instead." }, status: :unprocessable_entity
      end
      body = params[:body].to_s.strip
      return render json: { error: "Message can't be empty." }, status: :unprocessable_entity if body.empty?

      result = Whatsapp::Client.for(current_workspace).send_text(contact:, body:)
      message = current_workspace.messages.create!(
        contact:, direction: "outbound", body:,
        status: result.ok? ? "sent" : "failed", wa_message_id: result.wa_message_id, error_message: result.error
      )
      # Mock mode has no Meta webhooks, so nothing else would ever move this off
      # "sent" — the simulation has to stand in for the receipts.
      MockLifecycleJob.perform_later(message.id) if result.ok? && !current_workspace.live?
      render json: message.inbox_json, status: result.ok? ? :created : :bad_gateway
    end

    # Message ONE contact outside the window: approved template only.
    def send_template
      convo = find_convo
      contact = convo.contact
      unless contact.opt_in_status == "opted_in"
        return render json: { error: "This contact hasn't opted in — record consent first." }, status: :unprocessable_entity
      end
      template = current_workspace.message_templates.approved.find_by(id: params[:message_template_id])
      return render json: { error: "Pick an approved template." }, status: :unprocessable_entity if template.nil?
      if template.blocked?
        return render json: { error: "This template has been blocked by the platform." }, status: :unprocessable_entity
      end

      values = Array(params[:variable_values]).map(&:to_s)
      result = Whatsapp::Client.for(current_workspace).send_template(contact:, template:, values:)
      message = current_workspace.messages.create!(
        contact:, direction: "outbound", body: template.render(values, contact.name),
        status: result.ok? ? "sent" : "failed", wa_message_id: result.wa_message_id, error_message: result.error
      )
      MockLifecycleJob.perform_later(message.id) if result.ok? && !current_workspace.live?
      render json: message.inbox_json, status: result.ok? ? :created : :bad_gateway
    end

    # PATCH /v1/conversations/:id/assign  body: { user_id | "me" | null }
    def assign
      convo = find_convo
      # Resolve through the workspace's own users: an unscoped id would hand a
      # customer conversation to someone in another tenant. Unknown id → 404.
      user_id =
        if params[:user_id] == "me"
          current_user.id
        elsif params[:user_id].present?
          current_workspace.users.find(params[:user_id]).id
        end
      convo.update!(assigned_user_id: user_id)
      render json: detail(convo)
    end

    # PATCH /v1/conversations/:id/status  body: { status, snooze_until? }
    def status
      convo = find_convo
      new_status = params[:status].to_s
      return render json: { error: "Invalid status." }, status: :unprocessable_entity unless Conversation::STATUSES.include?(new_status)

      attrs = { status: new_status }
      attrs[:resolved_at] = new_status == "resolved" ? Time.current : nil
      attrs[:snooze_until] = params[:snooze_until].presence if new_status == "snoozed"
      convo.update!(attrs)
      render json: detail(convo)
    end

    # PATCH /v1/conversations/:id/read — mark everything up to now as read.
    def read
      convo = find_convo
      convo.update!(agent_read_at: Time.current)
      # Blue ticks: marking the latest inbound read covers everything before it.
      last_inbound = convo.messages.inbound.where.not(wa_message_id: nil).order(:created_at).last
      MarkReadJob.perform_later(last_inbound.id) if last_inbound
      render json: detail(convo)
    end

    # AI copilot: draft a reply for the agent to review/edit (NOT auto-sent).
    def suggest
      convo = find_convo
      last_inbound = convo.messages.inbound.order(:created_at).last
      return render json: { suggestion: nil, reason: "No customer message to reply to yet." } if last_inbound.nil?

      suggestion = Ai::Responder.new(current_workspace).call(contact: convo.contact, inbound_body: last_inbound.body)
      render json: { suggestion:, reason: suggestion ? nil : "Add a business profile or AI key in Settings to enable suggestions." }
    end

    private

    def find_convo
      current_workspace.conversations.find(params[:id])
    end

    def apply_filter(scope, filter)
      case filter
      when "mine" then scope.assigned_to(current_user.id).where.not(status: "resolved")
      when "unassigned" then scope.unassigned.where.not(status: "resolved")
      when "open" then scope.where(status: %w[open pending snoozed])
      when "resolved" then scope.where(status: "resolved")
      else scope
      end
    end

    def filter_counts
      base = current_workspace.conversations
      {
        all: base.count,
        mine: base.assigned_to(current_user.id).where.not(status: "resolved").count,
        unassigned: base.unassigned.where.not(status: "resolved").count,
        open: base.where(status: %w[open pending snoozed]).count,
        resolved: base.where(status: "resolved").count
      }
    end

    def summary(convo)
      last = convo.contact.messages.max_by(&:created_at)
      {
        id: convo.id, contact_id: convo.contact_id, name: convo.contact.name, wa_id: convo.contact.wa_id,
        status: convo.effective_status, assigned_user: convo.assigned_user&.slice(:id, :name),
        window_open: convo.window_open?, unread_count: convo.unread_count,
        last_message_at: last&.created_at, last_message: last&.body,
        last_direction: last&.direction, opt_in_status: convo.contact.opt_in_status
      }
    end

    def detail(convo)
      convo.as_json(only: %i[id status snooze_until assigned_user_id created_at])
           .merge(status: convo.effective_status, window_open: convo.window_open?,
                  assigned_user: convo.assigned_user&.slice(:id, :name))
    end

    def contact_context(contact)
      contact.as_json(only: %i[id name wa_id tags opt_in_status opt_in_source opted_in_at last_inbound_at created_at])
             .merge(
               window_open: contact.window_open?,
               message_count: contact.messages.count,
               first_seen: contact.created_at
             )
    end
  end
end
