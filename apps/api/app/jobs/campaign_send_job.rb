# Sends one campaign message to one contact. Idempotent: skips if a message
# for this (campaign, contact) pair already exists — safe to retry.
class CampaignSendJob < ApplicationJob
  include GoodJob::ActiveJobExtensions::Concurrency

  MAX_SEND_ATTEMPTS = 3

  # How many of this campaign queue's threads one WABA may hold at once. Meta
  # rate-limits per WABA anyway, so a tenant gains nothing from a second thread
  # that it doesn't take from every other tenant's campaign.
  def self.sends_per_waba = ENV.fetch("CAMPAIGN_SENDS_PER_WABA", 1).to_i

  queue_as :campaigns
  retry_on StandardError, wait: :polynomially_longer, attempts: 3

  # perform_limit, deliberately never enqueue_limit: enqueue_limit DISCARDS the
  # surplus job, and a discarded campaign send is a message the customer paid
  # for and nobody receives. Throttling execution is the goal; dropping work is
  # not. A throttled job is re-scheduled and runs later.
  good_job_control_concurrency_with(
    perform_limit: -> { self.class.sends_per_waba },
    key: -> { self.class.concurrency_key(arguments.first) }
  )

  # Registered AFTER the generic StandardError rule above so it wins the
  # rescue_handlers lookup. ConcurrencyExceededError descends from
  # StandardError, so without this a job that is merely waiting its turn burns
  # the three-attempt budget and is thrown away — silently losing sends under
  # exactly the load this throttle exists to survive.
  retry_on GoodJob::ActiveJobExtensions::Concurrency::ConcurrencyExceededError,
           wait: :polynomially_longer, attempts: Float::INFINITY

  # One tenant's 10k-contact blast must not hold every campaign thread while
  # another tenant's campaign waits. The WABA is the right unit: Meta scopes
  # throughput and rate limits to the account, not to the workspace, and a
  # workspace with two WABAs genuinely has two independent budgets.
  #
  # Falls back to the workspace for a line that has no WABA link yet — the
  # pre-asset-graph fallback chain is still live (docs/ASSET_GRAPH.md), and a
  # blank key would disable the throttle entirely rather than fail loudly.
  def self.concurrency_key(campaign_id)
    workspace_id, waba_id = Campaign
      .where(id: campaign_id)
      .joins("LEFT JOIN phone_numbers ON phone_numbers.id = campaigns.phone_number_id")
      .pick("campaigns.workspace_id", "phone_numbers.waba_id")

    return "campaign-sends:waba:#{waba_id}" if waba_id
    return "campaign-sends:workspace:#{workspace_id}" if workspace_id

    # The campaign is gone; perform will find that out and return. Keying it
    # with the others would let deleted rows throttle live ones.
    "campaign-sends:unknown:#{campaign_id}"
  end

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
    #
    # Rescheduled explicitly rather than by raising into retry_on, because the
    # right delay depends on WHICH limit Meta reported — a per-recipient
    # throttle needs minutes where a throughput limit needs seconds — and a
    # retry_on wait: proc only ever sees the attempt number.
    if !result.ok? && result.retryable? && executions <= MAX_SEND_ATTEMPTS
      return retry_job(wait: Whatsapp::Error.retry_delay(result.error_code, executions))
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
    # Same line, same question Whatsapp::Client.for just asked. Gated on the
    # workspace instead, a real send from a second-WABA line collected simulated
    # delivered/read receipts on top of Meta's own.
    MockLifecycleJob.perform_later(message.id) unless line.live?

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
