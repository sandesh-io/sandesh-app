module Campaigns
  # Fans a campaign out to its audience: one CampaignSendJob per contact.
  # Only dispatches from a launchable state (draft/scheduled), so a paused or
  # canceled campaign never sends. Idempotent at the campaign level via the
  # status gate.
  class Dispatcher
    LAUNCHABLE = %w[draft scheduled].freeze

    def initialize(campaign)
      @campaign = campaign
    end

    def call
      return unless LAUNCHABLE.include?(@campaign.status)
      # Credentials may have changed between scheduling and dispatch — never
      # mock-blast a half-connected workspace (guarded at create too).
      if @campaign.workspace.connection_incomplete?
        Rails.logger.warn("Dispatcher: campaign #{@campaign.id} not dispatched — WhatsApp connection incomplete")
        return
      end
      # The operator may block a template between scheduling and dispatch — a
      # policy take-down must stop the fan-out, not just new campaign creation.
      if @campaign.message_template.blocked?
        Rails.logger.warn("Dispatcher: campaign #{@campaign.id} not dispatched — template blocked by the platform")
        return
      end
      # Meta may have re-categorised the template into MARKETING between
      # scheduling and dispatch (template_category_update), leaving marketing
      # content with no unsubscribe line. Sending it breaches AU Spam Act s18 /
      # UK PECR reg 22(3)(c) per message, so the blast stops here.
      if @campaign.message_template.missing_marketing_opt_out?
        Rails.logger.warn("Dispatcher: campaign #{@campaign.id} not dispatched — marketing template has no opt-out")
        return
      end

      audience = @campaign.audience.to_a
      # Pin the sending line now: re-tagging lines mid-blast must not split one
      # campaign across two sender numbers (sender consistency + evidence).
      @campaign.update!(
        status: "sending", started_at: Time.current, total_count: audience.size,
        estimated_cost_cents: @campaign.estimate_cost_cents,
        # Re-snapshot: Meta may have re-categorised the template since this
        # campaign was created, and estimated_cost_cents beside it is priced from
        # the LIVE category. The snapshot has to answer "what was this blast,
        # actually" — the question that decides both the invoice and whether
        # AU/UK marketing rules applied to it.
        template_category: @campaign.message_template.category,
        phone_number: @campaign.workspace.campaign_phone_number
      )

      if audience.empty?
        @campaign.update!(status: "completed", completed_at: Time.current)
        return
      end

      audience.each { |contact| CampaignSendJob.perform_later(@campaign.id, contact.id) }
    end
  end
end
