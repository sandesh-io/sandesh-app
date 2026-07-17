require "csv"

module V1
  class ContactsController < ApplicationController
    def index
      contacts = current_workspace.contacts.order(created_at: :desc)
      render json: contacts.map { |c| serialize(c) }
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

    def contact_params
      params.permit(:name, :wa_id, tags: [])
    end

    def serialize(contact)
      contact.as_json(only: %i[id name wa_id tags opt_in_status opted_in_at opt_in_source last_inbound_at created_at])
             .merge(window_open: contact.window_open?)
    end
  end
end
