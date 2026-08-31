module V1
  class CampaignsController < ApplicationController
    # Meta re-categorised this template into MARKETING after approving it, and
    # the copy carries no unsubscribe. Editing an approved template happens in
    # WhatsApp Manager, not here, so the message says where to go.
    MARKETING_OPT_OUT_ERROR =
      "Meta re-categorised this template as marketing, and marketing messages must carry an unsubscribe. " \
      "Edit it in WhatsApp Manager (it will need re-approval), then re-sync your templates.".freeze

    NOT_A_DRAFT = "Only a draft campaign can be edited, launched or deleted.".freeze

    def index
      render json: current_workspace.campaigns.order(created_at: :desc).map { |c| serialize(c) }
    end

    def show
      campaign = current_workspace.campaigns.find(params[:id])
      messages = campaign.messages.includes(:contact).order(:created_at)
      render json: {
        campaign: serialize(campaign),
        template: campaign.message_template,
        messages: messages.map { |m| m.as_json.merge(contact: m.contact.slice(:id, :name, :wa_id)) }
      }
    end

    # POST /v1/campaigns/estimate — live audience size + cost preview for the builder.
    # Non-persisting: lets the wizard show "sends to N people · ~$X" before launch.
    def estimate
      draft = build_campaign
      audience = draft.audience
      render json: {
        audience_count: audience.count,
        sample: audience.limit(5).pluck(:name),
        estimated_cost_cents: draft.estimate_cost_cents,
        template_category: draft.message_template&.category
      }
    end

    # POST /v1/campaigns — launches immediately (or schedules), unless
    # `draft: true`, which saves the work and sends nothing.
    def create
      campaign = build_campaign

      if draft_requested?
        campaign.status = "draft"
        return render json: { error: "Pick a template." }, status: :unprocessable_entity if campaign.message_template.nil?

        campaign.save!
        return render json: serialize(campaign), status: :created
      end

      if (blocker = send_blocker(campaign))
        return render json: { error: blocker }, status: :unprocessable_entity
      end

      launch_now(campaign)
      render json: serialize(campaign), status: :created
    end

    # PATCH /v1/campaigns/:id — drafts only. Everything past draft has either
    # left for Meta or is a record of what did, and neither is editable.
    def update
      campaign = current_workspace.campaigns.find(params[:id])
      return conflict(NOT_A_DRAFT) unless campaign.draft?

      campaign.assign_attributes(campaign_params)
      if params.key?(:message_template_id)
        template = current_workspace.message_templates.find_by(id: params[:message_template_id])
        return conflict("Pick a template.") if template.nil?

        campaign.message_template = template
      end
      campaign.save!
      render json: serialize(campaign)
    end

    # POST /v1/campaigns/:id/launch — send (or schedule) a saved draft. Every
    # guard from #create runs here too: a draft can sit for weeks while its
    # template gets paused, its audience opts out, or the connection lapses.
    def launch
      campaign = current_workspace.campaigns.find(params[:id])

      # Lock for the same reason #resume does: two clicks land two dispatch
      # jobs, both read a launchable status, and both fan out. CampaignSendJob
      # is idempotent per (campaign, contact) so nobody gets messaged twice
      # either way — this keeps the campaign's own counters honest.
      campaign.with_lock do
        return conflict(NOT_A_DRAFT) unless campaign.draft?
        if (blocker = send_blocker(campaign))
          return render json: { error: blocker }, status: :unprocessable_entity
        end

        launch_now(campaign)
      end

      render json: serialize(campaign)
    end

    # DELETE /v1/campaigns/:id — drafts only. A campaign that sent anything is
    # the record that it sent it; consent evidence and delivery history both
    # hang off it.
    def destroy
      campaign = current_workspace.campaigns.find(params[:id])
      return conflict(NOT_A_DRAFT) unless campaign.draft?

      campaign.destroy!
      head :no_content
    end

    # POST /v1/campaigns/:id/pause — stop sending further messages (already-sent stay).
    def pause
      campaign = current_workspace.campaigns.find(params[:id])
      return conflict("Only a sending campaign can be paused.") unless campaign.status == "sending"

      campaign.update!(status: "paused", paused_at: Time.current)
      render json: serialize(campaign)
    end

    # POST /v1/campaigns/:id/resume — re-queue the remaining (unsent) audience.
    def resume
      campaign = current_workspace.campaigns.find(params[:id])

      # Lock: two concurrent resumes would both read "paused", both enqueue the
      # remaining audience, and race CampaignSendJob's exists? guard into
      # double-messaging customers.
      # The operator may have blocked the template while this campaign sat
      # paused — fail loudly instead of flipping to "sending" and letting every
      # job no-op into a silent freeze.
      if campaign.message_template.blocked?
        return conflict("This template has been blocked by the platform.")
      end
      if campaign.message_template.missing_marketing_opt_out?
        return conflict(MARKETING_OPT_OUT_ERROR)
      end

      remaining = []
      campaign.with_lock do
        return conflict("Only a paused campaign can be resumed.") unless campaign.status == "paused"

        already = campaign.messages.distinct.pluck(:contact_id).compact
        remaining = campaign.audience.where.not(id: already).to_a

        # The audience can shrink while a campaign is paused (opt-outs, deletions).
        # total_count is the finish line CampaignSendJob checks, so leaving the
        # pre-pause number in place strands the campaign in "sending" forever.
        if remaining.empty?
          campaign.update!(status: "completed", completed_at: Time.current, paused_at: nil,
                           total_count: already.size)
        else
          campaign.update!(status: "sending", paused_at: nil, total_count: already.size + remaining.size)
        end
      end

      remaining.each { |contact| CampaignSendJob.perform_later(campaign.id, contact.id) }
      render json: serialize(campaign)
    end

    # POST /v1/campaigns/:id/cancel — stop for good (scheduled or sending/paused).
    def cancel
      campaign = current_workspace.campaigns.find(params[:id])
      unless Campaign::ACTIVE_STATUSES.include?(campaign.status)
        return conflict("Only a scheduled, sending, or paused campaign can be canceled.")
      end

      campaign.update!(status: "canceled", canceled_at: Time.current)
      render json: serialize(campaign)
    end

    # POST /v1/campaigns/:id/duplicate — clone as an editable draft (no counts).
    def duplicate
      source = current_workspace.campaigns.find(params[:id])
      copy = current_workspace.campaigns.create!(
        message_template: source.message_template,
        name: "#{source.name} (copy)",
        audience_tag: source.audience_tag,
        audience_tags: source.audience_tags,
        exclude_tags: source.exclude_tags,
        variable_values: source.variable_values,
        status: "draft"
      )
      render json: serialize(copy), status: :created
    end

    private

    # Everything that must be true for a blast to leave. Shared by #create and
    # #launch so a draft launched a fortnight later meets the same bar as one
    # sent from the wizard.
    def send_blocker(campaign)
      if current_workspace.connection_incomplete?
        return "Your WhatsApp connection is incomplete — finish adding credentials in Settings (or switch on demo mode) before sending. Sends would otherwise be simulated while looking real."
      end

      template = campaign.message_template
      return "Pick a template." if template.nil?
      return "Message template must be approved by Meta before sending" if template.status != "approved"
      return "This template has been blocked by the platform." if template.blocked?
      return MARKETING_OPT_OUT_ERROR if template.missing_marketing_opt_out?
      return "No opted-in contacts match this audience." if campaign.audience.none?

      if (missing = missing_variables(campaign)).any?
        return "Fill in template variable#{'s' if missing.many?} #{missing.join(', ')} — Meta rejects empty parameters."
      end

      nil
    end

    # Cost is priced at launch, never carried from the draft: the audience it
    # was estimated against may have grown, shrunk or opted out since.
    def launch_now(campaign)
      scheduled = parse_time(params[:scheduled_at])
      campaign.estimated_cost_cents = campaign.estimate_cost_cents

      if scheduled&.future?
        campaign.status = "scheduled"
        campaign.scheduled_at = scheduled
        campaign.save!
      else
        # Status stays "draft" — Campaigns::Dispatcher owns the flip to
        # "sending", and it only accepts a launchable (draft/scheduled) row.
        campaign.scheduled_at = nil
        campaign.save!
        CampaignDispatchJob.perform_later(campaign.id)
      end
    end

    def draft_requested?
      ActiveModel::Type::Boolean.new.cast(params[:draft]).present?
    end

    def build_campaign
      campaign = current_workspace.campaigns.new(campaign_params)
      campaign.message_template = current_workspace.message_templates.find_by(id: params[:message_template_id])
      campaign
    end

    def campaign_params
      params.permit(:name, :audience_tag, variable_values: [], audience_tags: [], exclude_tags: [])
    end

    # The BODY's {{1}} may be blank (auto-fills the contact's name); everything
    # else must be present. A link-suffix slot is never optional even when it
    # lands at position 1 (a template whose only variable is the URL tail):
    # there is no name fallback for it, and an empty suffix ships a broken URL.
    def missing_variables(campaign)
      template = campaign.message_template
      return [] if template.blank?

      values = Array(campaign.variable_values).map(&:to_s)
      optional = template.body_variable_count.positive? ? 0 : nil

      (0...template.variable_count).reject { |i| i == optional }
                                   .select { |i| values[i].to_s.strip.empty? }
                                   .map { |i| template.variables[i].presence || "{{#{i + 1}}}" }
    end

    def parse_time(raw)
      raw.present? ? Time.zone.parse(raw.to_s) : nil
    rescue ArgumentError
      nil
    end

    def conflict(message)
      render json: { error: message }, status: :unprocessable_entity
    end

    def serialize(campaign)
      campaign.as_json(except: %i[total_count sent_count delivered_count read_count failed_count replied_count])
              .merge(counts: campaign.counts)
    end
  end
end
