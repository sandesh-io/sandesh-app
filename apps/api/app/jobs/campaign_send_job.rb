# Sends one campaign message to one contact. Idempotent: skips if a message
# for this (campaign, contact) pair already exists — safe to retry.
class CampaignSendJob < ApplicationJob
  # A transient send failure (Meta rate limit, network): retried with backoff.
  # Terminal Meta errors (frequency cap, missing template…) never raise this —
  # retrying them just burns attempts against a verdict that won't change.
  class RetryableSendError < StandardError; end

  MAX_SEND_ATTEMPTS = 3

  queue_as :campaigns
  retry_on StandardError, wait: :polynomially_longer, attempts: 3
  retry_on RetryableSendError, wait: :polynomially_longer, attempts: MAX_SEND_ATTEMPTS + 1

  def perform(campaign_id, contact_id)
    campaign = Campaign.find(campaign_id)
    contact = Contact.find(contact_id)
    return unless campaign.status == "sending" # paused / canceled mid-send → stop
    # Operator kill switch: a suspended workspace sends nothing. The campaign
    # stays visibly frozen in "sending" — resuming after unsuspension is a
    # deliberate operator/tenant decision, not an automatic one.
    return if campaign.workspace.suspended?
    # Same kill-switch shape for a template the operator blocked mid-send: stop
    # quietly, leave the campaign visibly frozen in "sending".
    return if campaign.message_template.blocked?
    # Same shape again for a template Meta re-categorised into MARKETING mid-send
    # without an opt-out line: every remaining message would be a non-compliant
    # commercial message, so stop and leave the campaign visibly frozen.
    return if campaign.message_template.missing_marketing_opt_out?
    return if campaign.messages.exists?(contact_id: contact.id)

    # Consent may have changed since enqueue. The skip must shrink the finish line:
    # total_count was set when this job was queued, and finalize compares it against
    # sent+failed — a silent skip would leave the campaign in "sending" forever.
    unless contact.opt_in_status == "opted_in"
      Campaign.update_counters(campaign.id, total_count: -1)
      finalize(campaign)
      return
    end

    template = campaign.message_template
    # The line pinned at dispatch; resolve live for campaigns launched before
    # pinning existed.
    line = campaign.phone_number || campaign.workspace.campaign_phone_number
    # Same kill-switch shape again: the sending line was retired mid-blast, so
    # Meta would refuse every remaining message on it. Stop quietly and leave
    # the campaign visibly frozen in "sending" rather than recording a run of
    # identical failures against a number nobody is using any more.
    return unless line&.sendable?

    result = Whatsapp::Client.for(line).send_template(
      contact:, template:, values: campaign.variable_values
    )

    # No message recorded yet for this contact (idempotency guard above), so a
    # retry re-attempts the send cleanly. Out of attempts → fall through and
    # record the failure so the campaign can still finalize.
    if !result.ok? && result.retryable? && executions <= MAX_SEND_ATTEMPTS
      raise RetryableSendError, result.error
    end

    flag_template_out_of_sync(template, result)

    message = campaign.messages.create!(
      workspace: campaign.workspace,
      phone_number: line,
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
  rescue ActiveRecord::RecordNotUnique
    # A racing duplicate job won the unique (campaign_id, contact_id) index —
    # its row and counter bump stand; this one has nothing left to record.
    nil
  end

  private

  # 132000/132001 mean our local copy diverged from what Meta approved. Pause
  # it locally (with the reason) so the UI prompts a re-sync instead of letting
  # every remaining send fail the same way on the next campaign.
  def flag_template_out_of_sync(template, result)
    return if result.ok? || !Whatsapp::Error.template_out_of_sync?(result.error_code)
    return if template.status == "paused"

    template.update!(status: "paused", rejected_reason: result.error)
  end

  def finalize(campaign)
    campaign.reload
    return unless campaign.status == "sending"
    return unless campaign.sent_count + campaign.failed_count >= campaign.total_count

    campaign.update!(status: "completed", completed_at: Time.current)
  end
end
