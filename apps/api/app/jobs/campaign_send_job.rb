# Sends one campaign message to one contact. Idempotent: skips if a message
# for this (campaign, contact) pair already exists — safe to retry.
class CampaignSendJob < ApplicationJob
  queue_as :campaigns
  retry_on StandardError, wait: :polynomially_longer, attempts: 3

  def perform(campaign_id, contact_id)
    campaign = Campaign.find(campaign_id)
    contact = Contact.find(contact_id)
    return unless campaign.status == "sending" # paused / canceled mid-send → stop
    return if campaign.messages.exists?(contact_id: contact.id)
    return unless contact.opt_in_status == "opted_in" # consent may have changed since enqueue

    template = campaign.message_template
    result = Whatsapp::Client.for(campaign.workspace).send_template(
      contact:, template:, values: campaign.variable_values
    )

    message = campaign.messages.create!(
      workspace: campaign.workspace,
      contact:,
      direction: "outbound",
      body: template.render(campaign.variable_values, contact.name),
      status: result.ok? ? "sent" : "failed",
      wa_message_id: result.wa_message_id,
      error_message: result.error
    )

    Campaign.update_counters(campaign.id, result.ok? ? { sent_count: 1 } : { failed_count: 1 })
    MockLifecycleJob.perform_later(message.id) unless campaign.workspace.live?

    finalize(campaign)
  end

  private

  def finalize(campaign)
    campaign.reload
    return unless campaign.status == "sending"
    return unless campaign.sent_count + campaign.failed_count >= campaign.total_count

    campaign.update!(status: "completed", completed_at: Time.current)
  end
end
