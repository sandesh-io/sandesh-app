module V1
  class ConversationsController < ApplicationController
    # A retired line keeps its threads — they are the customer's record of what
    # was said — but Meta has deregistered the number, so nothing new leaves on
    # it. The thread stays open and readable; only sending is closed.
    RETIRED_LINE_ERROR = "This line has been removed. Reply from a line that's still connected.".freeze

    # GET /v1/conversations?filter=all|mine|unassigned|open|resolved&q=&phone_number_id=
    def index
      # The line filter narrows the whole surface — list AND tab counts — so the
      # numbers above the list never contradict the rows underneath it.
      base = visible_conversations
      base = base.where(phone_number_id: params[:phone_number_id]) if params[:phone_number_id].present?

      scope = base.includes(:contact, :assigned_user, :phone_number)
      scope = apply_filter(scope, params[:filter])
      if params[:q].present?
        ids = current_workspace.contacts.where("name ILIKE :q OR wa_id ILIKE :q", q: "%#{params[:q]}%").select(:id)
        scope = scope.where(contact_id: ids)
      end

      convos = scope.by_activity.limit(200).to_a
      # Two batch lookups instead of two queries per row: at 200 conversations the
      # per-row version was ~400 queries and loaded every message of every contact.
      last_messages = last_message_by_thread(convos)
      unreads = unread_counts(convos)

      render json: {
        conversations: convos.map { |c| summary(c, last_messages[[ c.contact_id, c.phone_number_id ]], unreads[c.id] || 0) },
        counts: filter_counts(base)
      }
    end

    # POST /v1/conversations  body: { contact_id }
    # Opens (or reuses) the thread for a contact. Contacts who have never messaged in
    # have no conversation row yet, so "Message this person" needs a way to start one.
    def create
      contact = current_workspace.contacts.find(params[:contact_id])
      # create_or_find_by!: two simultaneous "Message this person" clicks race the
      # unique (phone_number_id, contact_id) index — this absorbs the collision.
      # The block runs on the create path only, so opening a brand-new thread in a
      # private inbox claims it (an unowned row would be invisible to the very
      # person who just opened it) while an existing thread keeps its owner.
      convo = current_workspace.conversations.create_or_find_by!(
        contact_id: contact.id, phone_number: current_workspace.default_phone_number
      ) do |c|
        c.assigned_user_id = current_user.id if current_workspace.private_inbox?
      end
      # Found, not created, and it belongs to a teammate: reusing it here would
      # hand over their thread. It has to read as absent.
      raise ActiveRecord::RecordNotFound unless convo.previously_new_record? || convo.visible_to?(current_user)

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
      # Gate on THIS thread's window: Meta runs the 24h timer per (business
      # number, customer) pair, so the conversation — not the contact — owns it.
      return render json: { error: RETIRED_LINE_ERROR }, status: :unprocessable_entity unless convo.phone_number.sendable?
      unless convo.window_open?
        return render json: { error: "24-hour window is closed. Send an approved template instead." }, status: :unprocessable_entity
      end
      body = params[:body].to_s.strip
      return render json: { error: "Message can't be empty." }, status: :unprocessable_entity if body.empty?

      result = Whatsapp::Client.for(convo.phone_number).send_text(contact:, body:)
      message = current_workspace.messages.create!(
        contact:, phone_number: convo.phone_number, direction: "outbound", body:,
        status: result.ok? ? "sent" : "failed", wa_message_id: result.wa_message_id, error_message: result.error
      )
      # Mock mode has no Meta webhooks, so nothing else would ever move this off
      # "sent" — the simulation has to stand in for the receipts. Asked of the
      # LINE, matching the gate Whatsapp::Client.for used to pick the transport.
      MockLifecycleJob.perform_later(message.id) if result.ok? && !convo.phone_number.live?
      render json: message.inbox_json, status: result.ok? ? :created : :bad_gateway
    end

    # Message ONE contact outside the window: approved template only.
    def send_template
      convo = find_convo
      contact = convo.contact
      return render json: { error: RETIRED_LINE_ERROR }, status: :unprocessable_entity unless convo.phone_number.sendable?
      unless contact.opt_in_status == "opted_in"
        return render json: { error: "This contact hasn't opted in — record consent first." }, status: :unprocessable_entity
      end
      template = current_workspace.message_templates.approved.find_by(id: params[:message_template_id])
      return render json: { error: "Pick an approved template." }, status: :unprocessable_entity if template.nil?
      if template.blocked?
        return render json: { error: "This template has been blocked by the platform." }, status: :unprocessable_entity
      end
      # The per-message unsubscribe duty is per message, not per blast — a 1:1
      # marketing send with no opt-out breaches it exactly as a campaign does.
      if template.missing_marketing_opt_out?
        return render json: { error: CampaignsController::MARKETING_OPT_OUT_ERROR }, status: :unprocessable_entity
      end

      values = Array(params[:variable_values]).map(&:to_s)
      # This is the per-contact path for dynamic links — an order reference, a
      # booking id. Sending it blank delivers a button that goes nowhere, so
      # refuse here rather than let Meta accept a broken URL.
      if (blank = template.blank_link_suffixes(values)).any?
        return render json: { error: "Fill in the link ending for #{blank.to_sentence} before sending." }, status: :unprocessable_entity
      end

      result = Whatsapp::Client.for(convo.phone_number).send_template(contact:, template:, values:)
      message = current_workspace.messages.create!(
        contact:, phone_number: convo.phone_number,
        direction: "outbound", body: template.render(values, contact.name),
        status: result.ok? ? "sent" : "failed", wa_message_id: result.wa_message_id, error_message: result.error
      )
      MockLifecycleJob.perform_later(message.id) if result.ok? && !convo.phone_number.live?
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
      # Unassigning on a private inbox is a one-way door: the moment the row loses
      # its owner it drops out of the member's view and they cannot take it back.
      # Owners are exempt — they can see everything, and they need this to reset a
      # mis-routed thread.
      if user_id.nil? && current_workspace.private_inbox? && !current_user.owner?
        return render json: { error: "Hand this conversation to a teammate instead of unassigning it." },
                      status: :unprocessable_entity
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
      visible_conversations.find(params[:id])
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

    # Counts follow the same visibility gate (and line filter) as the list — an
    # "all" tab that counted threads the member can't open would just contradict
    # the list underneath it. One grouped query covers all five tabs: every
    # bucket is a slice of (status × assignee).
    def filter_counts(base)
      counts = Hash.new(0)
      base.group(:status, :assigned_user_id).count.each do |(status, assigned_user_id), n|
        counts[:all] += n
        if status == "resolved"
          counts[:resolved] += n
        else
          counts[:open] += n
          counts[:mine] += n if assigned_user_id == current_user.id
          counts[:unassigned] += n if assigned_user_id.nil?
        end
      end
      %i[all mine unassigned open resolved].index_with { |key| counts[key] }
    end

    # One row per (contact, line) via DISTINCT ON, riding
    # index_messages_on_contact_id_and_created_at. Keyed pairwise so a row's
    # preview always comes from ITS thread — a contact with threads on two lines
    # must never show one line's message on the other's row.
    def last_message_by_thread(convos)
      return {} if convos.empty?

      Message.where(contact_id: convos.map(&:contact_id), phone_number_id: convos.map(&:phone_number_id).uniq)
             .select("DISTINCT ON (contact_id, phone_number_id) id, contact_id, phone_number_id, body, direction, created_at")
             .order("contact_id, phone_number_id, created_at DESC, id DESC")
             .index_by { |m| [ m.contact_id, m.phone_number_id ] }
    end

    # Unread means "inbound since this conversation's own agent_read_at", so the
    # cutoff differs per row — join it in and let Postgres group, rather than
    # issuing one COUNT per conversation.
    def unread_counts(convos)
      return {} if convos.empty?

      Conversation.where(id: convos.map(&:id))
                  .joins("JOIN messages ON messages.contact_id = conversations.contact_id
                          AND messages.phone_number_id = conversations.phone_number_id")
                  .where("messages.direction = 'inbound'")
                  .where("messages.created_at > COALESCE(conversations.agent_read_at, '-infinity'::timestamp)")
                  .group("conversations.id").count
    end

    def summary(convo, last, unread)
      {
        id: convo.id, contact_id: convo.contact_id, name: convo.contact.name, wa_id: convo.contact.wa_id,
        status: convo.effective_status, assigned_user: convo.assigned_user&.slice(:id, :name),
        window_open: convo.window_open?, unread_count: unread,
        last_message_at: last&.created_at, last_message: last&.body,
        last_direction: last&.direction, opt_in_status: convo.contact.opt_in_status,
        phone_number: line_json(convo.phone_number)
      }
    end

    def detail(convo)
      convo.as_json(only: %i[id status snooze_until assigned_user_id created_at])
           .merge(status: convo.effective_status, window_open: convo.window_open?,
                  assigned_user: convo.assigned_user&.slice(:id, :name),
                  phone_number: line_json(convo.phone_number))
    end

    # Which line this thread lives on — the composer shows where a reply sends
    # from, and rows carry a line chip once the workspace has more than one.
    def line_json(line)
      { id: line.id, label: line.label, purpose: line.purpose }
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
