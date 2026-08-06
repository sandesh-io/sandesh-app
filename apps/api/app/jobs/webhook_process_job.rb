# Processes one stored Meta webhook event: delivery receipts + inbound messages.
# Controller stores raw payload fast and returns 200; this job does the work.
class WebhookProcessJob < ApplicationJob
  queue_as :webhooks
  retry_on StandardError, wait: :polynomially_longer, attempts: 5

  # WABA-level events. These carry no `metadata.phone_number_id`, so they route
  # by the WABA id Meta puts in `entry.id` instead of by phone number — the
  # SECOND documented exception to "never resolve a workspace outside
  # current_user.workspace" (see CLAUDE.md). Field names and payload shapes
  # verified against Meta's webhook reference on 2026-08-03, and re-verified
  # for the two additions on 2026-08-07.
  ACCOUNT_FIELDS = %w[
    account_update
    account_review_update
    business_capability_update
    phone_number_quality_update
    phone_number_name_update
  ].freeze

  # Meta's verdicts on a WABA policy review. Anything outside this list is a
  # vocabulary we don't understand — recording it would put an unreadable string
  # in front of the customer.
  REVIEW_DECISIONS = %w[APPROVED REJECTED PENDING DEFERRED].freeze

  # `max_daily_conversation_per_phone` is the deprecated integer form of the
  # tier (removed February 2026) and Meta's own reference still shows a raw
  # integer in the example payload for the replacement key. Normalising both
  # into the TIER_* vocabulary keeps one column speaking one language.
  CONVERSATION_CAP_TIERS = {
    250 => "TIER_250",
    1_000 => "TIER_1K",
    2_000 => "TIER_2K",
    10_000 => "TIER_10K",
    100_000 => "TIER_100K",
    -1 => "TIER_UNLIMITED"
  }.freeze

  # The customer's WhatsApp account is no longer reachable through Sandesh:
  # they removed the app, offboarded, deleted the account, or Meta banned it.
  # Credentials stay on the row — reconnecting must not cost them their data.
  CONNECTION_LOST_EVENTS = {
    "PARTNER_REMOVED" => "This WhatsApp Business Account was disconnected from Sandesh.",
    "PARTNER_APP_UNINSTALLED" => "Sandesh was removed from this WhatsApp Business Account.",
    "ACCOUNT_OFFBOARDED" => "This WhatsApp Business Account was offboarded at Meta.",
    "ACCOUNT_DELETED" => "This WhatsApp Business Account was deleted at Meta.",
    "DISABLED_UPDATE" => "Meta has disabled this WhatsApp Business Account."
  }.freeze

  RECONNECTED_EVENTS = %w[PARTNER_ADDED PARTNER_APP_INSTALLED ACCOUNT_RECONNECTED].freeze

  def perform(webhook_event_id)
    event = WebhookEvent.find(webhook_event_id)
    return if event.processed_at.present?

    unrouted = []
    Array(event.payload["entry"]).each do |entry|
      Array(entry["changes"]).each do |change|
        if change["field"] == "message_template_status_update"
          process_template_status(change["value"] || {})
          next
        end

        if ACCOUNT_FIELDS.include?(change["field"])
          process_account_change(entry["id"].to_s, change["field"], change["value"] || {}, entry_time(entry))
          next
        end

        value = change["value"] || {}
        # Multi-tenant routing: Meta stamps every event with the receiving number.
        # No match → never guess a tenant; ack and record it instead (below). The
        # presence guard matters: mock workspaces hold rows with a NULL meta id,
        # and find_by(meta_phone_number_id: nil) would happily "route" to one.
        meta_id = value.dig("metadata", "phone_number_id").to_s.presence
        phone_number = meta_id && (PhoneNumber.find_by(meta_phone_number_id: meta_id) || adopt_env_line(meta_id))
        process_statuses(Array(value["statuses"]))
        if phone_number
          process_inbound(phone_number, value)
        elsif Array(value["messages"]).any?
          # "(missing)" and not nil: Array#any? skips nils, and an event with no
          # metadata at all must still be recorded as unroutable, not silently acked.
          unrouted << (meta_id || "(missing)")
        end
      end
    end

    # Unroutable inbounds are acked, not retried — retrying can't conjure the
    # workspace, and Meta would keep redelivering forever.
    error = "unroutable phone_number_id: #{unrouted.uniq.join(', ')}" if unrouted.any?
    Rails.logger.warn("WebhookProcessJob: #{error} (event #{event.id})") if error
    event.update!(processed_at: Time.current, processing_error: error)
  rescue StandardError => e
    event&.update(processing_error: e.message)
    raise
  end

  private

  # Self-heal for the documented single-business `.env` go-live: the workspace
  # column is NULL, so the default row may never have learned its Meta id, and
  # every inbound — including STOP replies — would be dropped as unroutable
  # while campaigns keep sending (a functional-unsubscribe failure, not a
  # cosmetic one). When the event's number is exactly the ENV-configured one,
  # adopt the id onto the default row of the workspace those credentials belong
  # to. Any ambiguity: refuse and record it unrouted; never guess a tenant.
  def adopt_env_line(meta_id)
    return nil unless ENV["WHATSAPP_PHONE_NUMBER_ID"] == meta_id

    workspace = env_credentialed_workspace
    return nil unless workspace&.live?

    line = workspace.default_phone_number
    return nil unless line && line.meta_phone_number_id.nil?

    line.update!(meta_phone_number_id: meta_id)
    line
  rescue ActiveRecord::RecordNotUnique
    PhoneNumber.find_by(meta_phone_number_id: meta_id) # lost a benign race
  end

  # The single workspace `.env` credentials resolve for — same gate as
  # Whatsapp::Credentials.env_fallback?, expressed as a lookup. Bound
  # explicitly by id, or, only where that gate is open (non-production), the
  # sole unconfigured live workspace. Two candidates means the install is
  # multi-tenant and no adoption is safe.
  def env_credentialed_workspace
    bound = ENV["WHATSAPP_ENV_WORKSPACE_ID"].presence
    return Workspace.find_by(id: bound) if bound
    return nil if Rails.env.production?

    candidates = Workspace.where(phone_number_id: nil, force_mock: false).limit(2).to_a
    candidates.first if candidates.one?
  end

  # Account-level events, routed by the WABA id in entry.id. No match → drop it:
  # these events name no phone number, so there is nothing to guess with, and
  # guessing a tenant here would flip the wrong customer's connection off.
  def process_account_change(waba_id, field, value, event_time)
    # Asset graph first, legacy column as fallback: a WABA connected before the
    # graph existed (or one whose backfill was skipped) still has to route, and
    # degrading to the old lookup is exactly the pre-graph behaviour. Both fail
    # closed — no match, no guess.
    waba = waba_id.presence && Waba.find_by(waba_id: waba_id)
    workspace = waba&.workspace || (waba_id.presence && Workspace.find_by(waba_id: waba_id))
    return if workspace.nil?

    # Matched by the legacy column: the row this workspace's credentials already
    # resolve through is where its WABA-level facts belong. Still possibly nil —
    # a pre-graph workspace with no row at all — and every handler that writes to
    # the graph must tolerate that.
    waba ||= workspace.primary_waba

    case field
    when "account_update" then apply_account_update(workspace, value)
    when "account_review_update" then apply_account_review(workspace, waba, value, event_time)
    when "business_capability_update" then apply_business_capability(workspace, waba, value, event_time)
    when "phone_number_quality_update" then apply_quality_update(workspace, value)
    when "phone_number_name_update" then apply_name_update(workspace, value)
    end
  end

  # Meta's clock for the event, not ours: queue latency and retries mean the
  # order these land in says nothing about the order they happened in. Absent or
  # zero → nil, and the caller degrades to last-write-wins (today's behaviour).
  def entry_time(entry)
    ts = entry["time"].to_i
    ts.positive? ? Time.zone.at(ts) : nil
  end

  # True when this event predates the one already recorded on the row. Both
  # anchors must be present to compare — an unanchored event can't be shown to
  # be stale, and refusing it would drop the first real signal.
  def stale?(recorded_at, event_time)
    recorded_at.present? && event_time.present? && event_time < recorded_at
  end

  # The outcome of Meta's policy review of the whole WABA. Deliberately separate
  # from business verification (MetaBusiness#verification_status): different
  # axis, different failure, and inferring one from the other would tell a
  # customer they're verified when Meta only means they aren't banned.
  def apply_account_review(workspace, waba, value, event_time)
    decision = value["decision"].to_s.upcase.presence
    return unless REVIEW_DECISIONS.include?(decision)
    return if stale?(waba&.account_review_at, event_time)

    previous = waba&.account_review_status || workspace.account_review_status
    waba&.update!(account_review_status: decision, account_review_at: event_time || Time.current)
    # Dual-write: the workspaces columns are still authoritative back-compat and
    # the connection card reads them (docs/ASSET_GRAPH.md step 3 is not done).
    workspace.update!(account_review_status: decision)

    return if decision == previous || decision == "APPROVED"

    notify(workspace, "WhatsApp account review",
           decision == "REJECTED" ?
             "Meta rejected the review of your WhatsApp Business Account. Check WhatsApp Manager for the reason." :
             "Meta is reviewing your WhatsApp Business Account (#{decision.downcase}).")
  end

  # Portfolio-level capability: how many conversations a day this account may
  # start, and how many numbers it may hold. No display_phone_number in the
  # payload — this describes the account, never one line.
  def apply_business_capability(workspace, waba, value, event_time)
    return if waba.nil? # pre-graph workspace: nowhere truthful to put this
    return if stale?(waba.capability_updated_at, event_time)

    tier = normalized_tier(value["max_daily_conversations_per_business"]) ||
           normalized_tier(value["max_daily_conversation_per_phone"])
    max_numbers = value["max_phone_numbers_per_waba"] || value["max_phone_numbers_per_business"]

    updates = { messaging_tier: tier, max_phone_numbers: max_numbers&.to_i }.compact
    return if updates.empty?

    previous = waba.messaging_tier
    waba.update!(updates.merge(capability_updated_at: event_time || Time.current))

    # Only a real change is news, and only once the customer had a tier to
    # compare against — the first sync is not a "limit change".
    return unless tier && previous.present? && tier != previous

    notify(workspace, "Messaging limit updated",
           "Meta moved your WhatsApp Business Account to the #{tier} daily conversation limit.")
  end

  # Accepts both shapes Meta ships: the TIER_* string and the raw daily cap
  # (deprecated February 2026, and still what the reference's own example
  # payload shows). Anything else is an unknown vocabulary — drop it rather
  # than store a number where the UI expects a tier.
  def normalized_tier(raw)
    return nil if raw.nil? || raw.to_s.strip.empty?
    return raw.to_s if raw.to_s.start_with?("TIER_")

    CONVERSATION_CAP_TIERS[raw.to_i]
  end

  def apply_account_update(workspace, value)
    event = value["event"].to_s

    if (reason = CONNECTION_LOST_EVENTS[event])
      detail = value.dig("ban_info", "waba_ban_state").presence ||
               value.dig("disconnection_info", "reason").presence
      workspace.connection_lost!([ reason, detail ].compact.join(" ").strip)
      notify(workspace, "WhatsApp disconnected", "#{reason} Reconnect in Settings to keep sending.")
      return
    end

    if RECONNECTED_EVENTS.include?(event) && workspace.connection_status == "connection_lost"
      workspace.update!(connection_status: "connected", connection_error: nil)
      return
    end

    # A violation or restriction is not a disconnection — messages still send.
    # It is, however, exactly the kind of thing an owner must hear about before
    # the next campaign makes it worse.
    case event
    when "ACCOUNT_VIOLATION"
      notify(workspace, "WhatsApp policy violation",
             "Meta flagged a policy violation on your WhatsApp Business Account: " \
             "#{value.dig('violation_info', 'violation_type').presence || 'see WhatsApp Manager'}.")
    when "ACCOUNT_RESTRICTION"
      types = Array(value["restriction_info"]).filter_map { |r| r["restriction_type"] }.uniq
      notify(workspace, "WhatsApp account restricted",
             "Meta placed a restriction on your account#{" (#{types.to_sentence})" if types.any?}.")
    end
  end

  # Meta's per-line tier changes. `current_limit` is being phased out in favour
  # of max_daily_conversations_per_business — read the new name first, fall back
  # while both are shipping.
  def apply_quality_update(workspace, value)
    line = line_by_display_number(workspace, value["display_phone_number"]) or return
    tier = value["max_daily_conversations_per_business"].presence || value["current_limit"].presence
    line.update!(messaging_tier: tier) if tier
  end

  def apply_name_update(workspace, value)
    line = line_by_display_number(workspace, value["display_phone_number"]) or return

    updates = { name_status: value["decision"].presence }.compact
    # Only an approved name is the name customers actually see.
    updates[:display_name] = value["requested_verified_name"] if value["decision"] == "APPROVED" && value["requested_verified_name"].present?
    line.update!(updates) if updates.any?
  end

  # Webhooks send bare digits ("15550783881"); the Graph phone-numbers endpoint
  # sends formatted ("+1 555 078 3881"). Compare on digits or nothing matches.
  def line_by_display_number(workspace, display_phone_number)
    digits = display_phone_number.to_s.gsub(/\D/, "").presence or return nil

    workspace.phone_numbers.detect { |n| n.display_phone_number.to_s.gsub(/\D/, "") == digits }
  end

  def notify(workspace, title, body)
    Notification.broadcast(workspace:, kind: "system", title:, body:, link: "/settings")
  end

  # Meta's template review verdicts: {event, message_template_id, reason}.
  # meta_template_id is Meta-globally unique, so the lookup is tenant-safe.
  def process_template_status(value)
    template = MessageTemplate.find_by(meta_template_id: value["message_template_id"].to_s) or return
    status = Whatsapp::Templates::StatusMap.local_for(value["event"]) or return

    template.update!(
      status:,
      rejected_reason: %w[rejected paused].include?(status) ? value["reason"].presence : nil
    )
  end

  # WhatsApp-level marketing opt-out: Meta fails the send and tells us the user
  # stopped marketing messages in-app. That's an opt-out signal as binding as STOP.
  META_MARKETING_OPTOUT_CODE = 131050

  def process_statuses(statuses)
    statuses.each do |st|
      message = Message.find_by(wa_message_id: st["id"]) or next
      before = message.status
      message.advance_status!(st["status"])

      if st["status"] == "failed"
        record_failure_details(message, st, advanced: message.status != before)
      end
      next if message.campaign_id.nil? || message.status == before

      case message.status
      when "delivered" then Campaign.update_counters(message.campaign_id, delivered_count: 1)
      when "read" then Campaign.update_counters(message.campaign_id, read_count: 1)
      when "failed" then Campaign.update_counters(message.campaign_id, failed_count: 1)
      end
    end
  end

  # Keep Meta's error verdict — without the code, a frequency-cap failure (131049)
  # and a hard opt-out (131050) look identical to "message failed".
  def record_failure_details(message, st, advanced:)
    error = Array(st["errors"]).first || {}
    code = error["code"]
    detail = [ code, error["title"].presence || error["message"].presence ].compact.join(": ").presence

    if advanced
      message.update!(error_message: detail) if detail && message.error_message.blank?
    else
      # Late failed receipt suppressed by the forward-only guard — keep a trace so
      # the raw receipt history stays reconstructable for compliance reporting.
      Rails.logger.info("WebhookProcessJob: suppressed late failed receipt for #{message.wa_message_id} (#{detail || 'no error detail'})")
    end

    return unless code.to_i == META_MARKETING_OPTOUT_CODE
    contact = message.contact
    contact.opt_out!(source: "meta_marketing_optout") unless contact.opt_in_status == "opted_out"
  end

  def process_inbound(phone_number, value)
    workspace = phone_number.workspace
    messages = Array(value["messages"])
    return if messages.empty?

    # Meta ships the sender's WhatsApp profile alongside the messages, keyed by wa_id.
    profiles = Array(value["contacts"]).index_by { |c| c["wa_id"].to_s.delete("^0-9") }

    messages.each do |im|
      wa_id = im["from"].to_s.delete("^0-9")
      next if wa_id.blank?

      # A live workspace must mirror Meta exactly. A simulated/demo inbound (injected
      # locally for demos) has no real conversation on Meta's side, so honouring it opens
      # a phantom 24h window — the agent then sends free-form text that Meta accepts but
      # never delivers (status stuck at "sent" forever). Ignore fabricated inbounds live.
      next if workspace.live? && Message.simulated_wa_id?(im["id"])

      # A reply may come from someone we never imported — provision the contact so the
      # conversation appears in the inbox instead of vanishing. Consent stays "unknown"
      # (they messaged us; that's not marketing opt-in), so campaigns still exclude them.
      contact = workspace.contacts.find_or_create_by!(wa_id:) do |c|
        c.name = profiles.dig(wa_id, "profile", "name").presence || "+#{wa_id}"
        c.opt_in_status = "unknown"
      end

      # A reaction is not a chat message — it decorates one. It gets no bubble and no
      # auto-reply, but it IS an inbound user event, so the 24h window still moves.
      if im["type"] == "reaction"
        process_reaction(workspace, contact, im)
        touch_window(contact, phone_number, inbound_timestamp(im) || Time.current)
        next
      end

      body = inbound_body(im)

      # A reply quotes the message it answers: Meta puts that message's wamid in
      # context.id. Stored so an inbound reply can be linked to the campaign message
      # it responded to (replied_count) and later render the quoted bubble.
      context_id = im.dig("context", "id").to_s.presence

      # Idempotent: Meta retries webhooks and jobs retry — the unique wa_message_id index
      # would otherwise raise on a duplicate and wedge the retry loop.
      message = workspace.messages.find_or_create_by!(wa_message_id: im["id"]) do |m|
        m.contact = contact
        m.phone_number = phone_number # the line Meta delivered it to
        m.direction = "inbound"
        m.body = body
        m.status = "delivered"
        m.context_wa_message_id = context_id
      end

      # Opt-out runs OUTSIDE the new-record guard: if a previous attempt stored the
      # message but died before opting out, the retry must still honour the STOP —
      # dropping an unsubscribe permanently is a legal violation, not a dupe.
      if opt_out_signal?(im, body) && contact.opt_in_status != "opted_out"
        contact.opt_out!(source: "inbound_keyword")
      end

      # Window bookkeeping also runs outside the guard: a retry that finds the stored
      # message must still open the 24h window if the first attempt died before this.
      touch_window(contact, phone_number, inbound_timestamp(im) || message.created_at)
      next unless message.previously_new_record? # already processed this exact inbound

      link_campaign_reply(workspace, message) if context_id
      AutoReplyJob.perform_later(message.id) if workspace.auto_reply_enabled?
    end
  end

  # An inbound reply that quotes a campaign message counts once toward that campaign's
  # replied_count. Guarded so a chatty customer sending several replies to the same
  # message can't inflate the funnel past the recipient count — only the first inbound
  # referencing a given quoted message bumps.
  def link_campaign_reply(workspace, inbound)
    quoted = workspace.messages.outbound.find_by(wa_message_id: inbound.context_wa_message_id)
    return if quoted&.campaign_id.nil?

    already_replied = workspace.messages.inbound
      .where(context_wa_message_id: inbound.context_wa_message_id)
      .where.not(id: inbound.id).exists?
    return if already_replied

    Campaign.update_counters(quoted.campaign_id, replied_count: 1)
  end

  # The customer reacted to (or un-reacted from) one of our messages. Meta omits the
  # `emoji` key entirely when a reaction is removed — an empty emoji is the removal
  # signal, not a blank reaction.
  #
  # Tenant-safe by construction: the target is looked up inside this workspace, so a
  # reaction quoting another tenant's wamid finds nothing and is dropped.
  def process_reaction(workspace, contact, im)
    target_wamid = im.dig("reaction", "message_id").to_s
    target = workspace.messages.find_by(wa_message_id: target_wamid)
    if target.nil?
      Rails.logger.info("WebhookProcessJob: reaction for unknown message #{target_wamid}")
      return
    end
    # Never attribute a reaction to the wrong conversation.
    return if target.contact_id != contact.id

    emoji = im.dig("reaction", "emoji").to_s
    if emoji.empty?
      target.reactions.by_contact.destroy_all
    else
      MessageReaction.set!(message: target, actor: "contact", emoji:, wa_message_id: im["id"])
    end
  end

  # Anchored to Meta's inbound timestamp (the clock the 24h window actually runs on)
  # so webhook/queue/retry latency can't hold the window open after Meta closed it.
  # A single conditional UPDATE, not read-then-write: jobs run concurrently (GoodJob
  # threads), and a stale in-memory check could let a retried old event overwrite a
  # newer inbound's timestamp.
  #
  # Two anchors move together: the contact-level one ("has this customer any open
  # window", used by contact views and summaries) and the conversation-level one
  # (the thread on THIS line — the one the reply gate enforces, matching Meta's
  # per-number scoping). A reaction to a campaign message may predate any thread;
  # then there is no conversation to touch, and nothing to reply in either.
  def touch_window(contact, phone_number, anchor)
    Contact.touch_window(contact.id, anchor)
    convo_id = contact.conversations.where(phone_number_id: phone_number.id).pick(:id)
    Conversation.touch_window(convo_id, anchor) if convo_id
  end

  # Meta stamps each inbound with the customer's send time (epoch seconds). Clamped
  # to now — a clock-skewed future timestamp must not open a window into the future.
  # Absent/zero (old stored payloads, simulated inbounds) → nil, caller falls back.
  def inbound_timestamp(im)
    ts = im["timestamp"].to_i
    return nil if ts <= 0

    [ Time.zone.at(ts), Time.current ].min
  end

  # A tapped quick-reply button (the template's "Stop" button) arrives as type
  # "button" / "interactive", not "text" — reading only text.body would render an
  # advertised unsubscribe button non-functional.
  def inbound_body(im)
    im.dig("text", "body") ||
      im.dig("button", "text") ||
      im.dig("interactive", "button_reply", "title") ||
      "[non-text message]"
  end

  # Check the visible text AND the button payload — Meta sends the developer-set
  # payload alongside the label, and either can carry the opt-out intent.
  def opt_out_signal?(im, body)
    Contact.opt_out_message?(body) ||
      Contact.opt_out_message?(im.dig("button", "payload")) ||
      Contact.opt_out_message?(im.dig("interactive", "button_reply", "id"))
  end
end
