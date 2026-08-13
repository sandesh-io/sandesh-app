# Step 9 of the onboarding flow: everything Sandesh needs to pull from Meta the
# moment a workspace connects — numbers, Cloud API registration, templates,
# business profile.
#
# Idempotent and safe to re-run: every step upserts, and a second run over an
# already-synced workspace changes nothing. Steps are isolated from each other
# on purpose — a WABA with no templates yet, or one number that won't register,
# must not cost the customer the numbers that DID sync. Failures are collected
# into connection_error and the workspace stays connected.
class ConnectionSyncJob < ApplicationJob
  queue_as :default

  def perform(workspace_id)
    workspace = Workspace.find_by(id: workspace_id)
    return if workspace.nil?

    # Simulate only when there is nothing anywhere to read WITH. Asked of the
    # workspace alone, a tenant whose primary token had gone while a second WABA
    # still held its own fell into sync_simulated — which stamps every line
    # registered / VERIFIED / CONNECTED, fabricating state onto lines Meta knows
    # are real. The per-line steps below (registration, business profile) each ask
    # their own line, so a mixed workspace syncs what it can and reports the rest
    # in connection_error.
    return sync_simulated(workspace) unless workspace.live? || any_line_live?(workspace)

    problems = []
    problems.concat(sync_numbers(workspace))
    problems.concat(register_numbers(workspace))
    problems.concat(sync_templates(workspace))
    problems.concat(sync_business_profile(workspace))
    problems.concat(sync_verification(workspace))
    problems.concat(sync_messaging_tier(workspace))

    workspace.update!(
      # Proof of reach for the credentials the WORKSPACE resolves — the primary
      # WABA's. A run that only got through on a second WABA's token says nothing
      # about the primary one, and stamping it here would hide a dead primary from
      # every staleness check that reads this column.
      token_verified_at: workspace.live? ? Time.current : workspace.token_verified_at,
      connection_error: problems.any? ? problems.join(" · ") : nil
    )
  end

  private

  # Retired lines excluded: a line that no longer sends must not be the reason we
  # treat the whole connection as real.
  def any_line_live?(workspace) = workspace.phone_numbers.active.includes(:waba).any?(&:live?)

  def sync_numbers(workspace)
    result = Whatsapp::PhoneNumberSync.call(workspace)
    return [ result.error ].compact unless result.ok?

    result.skipped
  end

  def register_numbers(workspace)
    workspace.phone_numbers.where(registered_at: nil).where.not(meta_phone_number_id: nil).filter_map do |number|
      result = Whatsapp::NumberRegistration.call(number)
      result.error unless result.ok?
    end
  end

  def sync_templates(workspace)
    result = Whatsapp::Templates::Import.call(workspace)
    result.ok ? [] : [ result.error ].compact
  end

  # The profile customers see in WhatsApp. Meta scopes it to the phone number,
  # so it is read PER LINE — under Design A every line is its own front door and
  # carries its own about text, address and website.
  #
  # Stored separately from `workspaces.business_profile`, which is free text the
  # owner writes for the AI responder and which Meta never sees. Same read path
  # as the Settings editor (Whatsapp::BusinessProfile.fetch), so an edit made
  # there re-reads identical here instead of being overwritten by a second
  # implementation of the same call.
  #
  # Isolated per line for the same reason every other step is isolated: one
  # line's profile failing must not cost the others theirs.
  def sync_business_profile(workspace)
    workspace.phone_numbers.active.where.not(meta_phone_number_id: nil).filter_map do |number|
      result = Whatsapp::BusinessProfile.fetch(number)
      "Business profile (#{number.label}): #{result.error}" unless result.ok?
    end
  end

  # Business verification, read off the WABA node as `business_verification_status`
  # (field name and its ten values verified against Meta's live WhatsApp
  # Business Account reference on 2026-08-07).
  #
  # Deliberately NOT inferred from account_review_status: that is Meta's policy
  # review of the WABA, a different axis with a different failure. Telling a
  # customer they are a verified business because Meta merely hasn't banned them
  # is the kind of wrong that only surfaces when they try to raise their limit.
  def sync_verification(workspace)
    waba_id = workspace.credentials.waba_id.presence or return []

    res = Meta::Graph.get(waba_id, { fields: "business_verification_status" },
                          token: workspace.credentials.access_token)
    return [ "Business verification: #{res.error}" ] unless res.ok?

    status = MetaBusiness.normalize_verification(res.body["business_verification_status"])
    return [] if status.nil? # a value we don't model — keep the answer we had

    business = workspace.primary_waba&.meta_business || workspace.meta_businesses.first
    return [] if business.nil? # nothing in the graph to hang it off yet

    business.verification_status = status
    business.verified_at ||= Time.current if status == "verified"
    business.save!
    []
  end

  # The account's daily conversation tier. `business_capability_update` is the
  # authoritative source (push, no field-name risk), so this read only fills the
  # gap for a WABA that connected before we were subscribed to its webhooks —
  # hence the capability_updated_at guard. A Graph read must never overwrite a
  # tier Meta pushed us.
  #
  # Its own request, not merged into the one above, on purpose: an unrecognised
  # name in `fields=` fails the WHOLE call with error 100, and Meta's own docs
  # disagree about whether this field exists on the WABA node. Isolated, a wrong
  # guess costs the tier and nothing else.
  def sync_messaging_tier(workspace)
    waba = workspace.primary_waba
    return [] if waba.nil? || waba.capability_updated_at.present?

    res = Meta::Graph.get(waba.waba_id, { fields: "whatsapp_business_manager_messaging_limit" },
                          token: workspace.credentials.access_token)
    # Not surfaced to the customer: the tier is a nice-to-have the webhook will
    # deliver anyway, and the field is not present on every API version.
    unless res.ok?
      Rails.logger.info("ConnectionSyncJob: messaging tier unavailable for WABA #{waba.waba_id} (#{res.error})")
      return []
    end

    tier = res.body["whatsapp_business_manager_messaging_limit"].to_s.strip.upcase.presence
    # capability_updated_at is left NULL deliberately: it anchors the WEBHOOK's
    # ordering, and stamping our read time into it would make the next push look
    # stale and get dropped.
    waba.update!(messaging_tier: tier) if tier
    []
  end

  # Simulated connection (Meta::MockEmbeddedSignup) or a workspace pinned to
  # mock: there is nothing at Meta to read. Mark the fabricated line usable so
  # the connected dashboard, the inbox line filter and campaign dispatch all
  # behave exactly as they will against a real WABA.
  def sync_simulated(workspace)
    workspace.phone_numbers.where(registered_at: nil).update_all(
      registered_at: Time.current,
      quality_rating: "GREEN",
      code_verification_status: "VERIFIED",
      meta_status: "CONNECTED",
      name_status: "APPROVED",
      updated_at: Time.current
    )
    # A faithful simulation, not a flattering one: a freshly connected account
    # that nobody has verified sits at Meta's entry tier. Showing "verified" here
    # would train the customer to expect a limit they don't have.
    workspace.primary_waba&.update!(messaging_tier: "TIER_250")
    workspace.meta_businesses.each { |b| b.update!(verification_status: "not_verified") if b.verification_status == "unknown" }
    workspace.update!(token_verified_at: Time.current, connection_error: nil)
  end
end
