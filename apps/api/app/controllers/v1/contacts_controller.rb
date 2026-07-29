require "csv"

module V1
  class ContactsController < ApplicationController
    def index
      contacts = current_workspace.contacts.order(created_at: :desc)
      render json: contacts.map { |c| serialize(c) }
    end

    # GET /v1/contacts/:id — detail with consent timeline + recent conversation.
    def show
      contact = current_workspace.contacts.find(params[:id])
      render json: serialize(contact).merge(
        consent_events: contact.consent_events.chronological.map { |e|
          e.as_json(only: %i[id event source created_at])
        },
        # Contacts stay workspace-wide — the consent ledger is contact-scoped legal
        # evidence, not a per-member record. The chat history is not: on a private
        # inbox, reading a teammate's thread from here would walk straight around
        # the /v1/conversations gate.
        recent_messages: thread_visible?(contact) ? recent_messages(contact) : [],
      )
    end

    def create
      contact = current_workspace.contacts.new(contact_params)
      if params[:consent] == true || params[:consent] == "true"
        contact.assign_attributes(opt_in_status: "opted_in", opted_in_at: Time.current,
                                  opt_in_source: params[:opt_in_source].presence || "manual_entry")
      end
      contact.save!
      render json: serialize(contact), status: :created
    end

    # PATCH /v1/contacts/:id — edit name / number / tags (not consent; that has its own path).
    def update
      contact = current_workspace.contacts.find(params[:id])
      contact.update!(contact_params)
      render json: serialize(contact)
    end

    # DELETE /v1/contacts/:id — removes the contact and their messages, conversations,
    # and consent history (dependent: :destroy).
    def destroy
      contact = current_workspace.contacts.find(params[:id])
      # Deleting a contact cascades their conversation, messages and consent
      # history. On a private inbox that would let one member silently destroy a
      # teammate's live thread, so the delete follows the same gate; the owner,
      # who can see every thread, keeps the unconditional delete.
      unless thread_visible?(contact)
        return render json: { error: "This contact's conversation belongs to a teammate — ask them or the workspace owner to delete it." },
                      status: :forbidden
      end

      contact.destroy!
      head :no_content
    end

    # POST /v1/contacts/bulk — one operation across many contacts.
    # body: { ids: [...], op: "opt_out" | "add_tag" | "remove_tag", tag: "..." }
    # NB: `op`, not `action` — `params[:action]` is reserved by Rails routing.
    def bulk
      ids = Array(params[:ids]).map(&:to_i).uniq
      scope = current_workspace.contacts.where(id: ids)
      op = params[:op].to_s
      tag = params[:tag].to_s.strip

      case op
      when "opt_out"
        scope.find_each { |c| c.opt_out!(source: "bulk action") unless c.opt_in_status == "opted_out" }
      when "add_tag"
        return render json: { error: "A tag is required." }, status: :unprocessable_entity if tag.empty?
        scope.find_each { |c| c.update!(tags: (c.tags + [ tag ]).uniq) }
      when "remove_tag"
        return render json: { error: "A tag is required." }, status: :unprocessable_entity if tag.empty?
        scope.find_each { |c| c.update!(tags: c.tags - [ tag ]) }
      else
        return render json: { error: "Unknown bulk operation." }, status: :unprocessable_entity
      end

      render json: { affected: scope.count }
    end

    # PATCH /v1/contacts/:id/opt_in — records consent WITH evidence (source + timestamp).
    def opt_in
      contact = current_workspace.contacts.find(params[:id])
      source = params[:source].to_s.strip
      return render json: { error: "Consent source is required (e.g. “phone call 2026-07-16”, “website form”)." }, status: :unprocessable_entity if source.empty?

      contact.opt_in!(source:)
      render json: serialize(contact)
    end

    # PATCH /v1/contacts/:id/opt_out
    def opt_out
      contact = current_workspace.contacts.find(params[:id])
      contact.opt_out!
      render json: serialize(contact)
    end

    # POST /v1/contacts/import — CSV bulk import.
    # Expected columns: name, wa_id[, tags] (tags ;-separated). Consent applies to ALL rows,
    # so only import lists where consent evidence genuinely exists.
    def import
      unless params[:consent] == true || params[:consent] == "true"
        return render json: { error: "Bulk import requires the consent attestation — only import contacts who agreed to receive WhatsApp messages." }, status: :unprocessable_entity
      end

      source = params[:opt_in_source].presence || "csv_import #{Time.current.to_date}"
      created = 0
      skipped = []

      CSV.parse(params[:csv].to_s, headers: true).each_with_index do |row, i|
        name = row["name"].to_s.strip
        wa_id = row["wa_id"].to_s.gsub(/[^\d]/, "")
        tags = row["tags"].to_s.split(";").map(&:strip).reject(&:empty?)

        contact = current_workspace.contacts.new(
          name:, wa_id:, tags:,
          opt_in_status: "opted_in", opted_in_at: Time.current, opt_in_source: source
        )
        if contact.save
          created += 1
        else
          skipped << { row: i + 2, wa_id: row["wa_id"], reason: contact.errors.full_messages.to_sentence }
        end
      end

      render json: { created:, skipped: }
    rescue CSV::MalformedCSVError => e
      render json: { error: "CSV parse failed: #{e.message}" }, status: :unprocessable_entity
    end

    private

    # A contact with no thread yet has nothing private about it (campaign sends
    # leave messages without opening a conversation). Once a thread exists, it
    # decides.
    def thread_visible?(contact)
      return true unless current_workspace.private_inbox?

      convo = current_workspace.conversations.find_by(contact_id: contact.id)
      convo.nil? || convo.visible_to?(current_user)
    end

    def recent_messages(contact)
      contact.messages.order(created_at: :desc).limit(20).map { |m|
        m.as_json(only: %i[id direction body status created_at])
      }.reverse
    end

    def contact_params
      params.permit(:name, :wa_id, tags: [])
    end

    def serialize(contact)
      contact.as_json(only: %i[id name wa_id tags opt_in_status opted_in_at opt_in_source last_inbound_at created_at])
             .merge(window_open: contact.window_open?)
    end
  end
end
