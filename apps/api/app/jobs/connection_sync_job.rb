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

    return sync_simulated(workspace) unless workspace.live?

    problems = []
    problems.concat(sync_numbers(workspace))
    problems.concat(register_numbers(workspace))
    problems.concat(sync_templates(workspace))
    problems.concat(sync_business_profile(workspace))

    workspace.update!(
      token_verified_at: Time.current,
      connection_error: problems.any? ? problems.join(" · ") : nil
    )
  end

  private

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

  # The profile customers see in WhatsApp — read-only here; edits go straight to
  # the Graph API from Settings. Stored separately from `business_profile`,
  # which is free text the owner writes for the AI responder.
  def sync_business_profile(workspace)
    meta_id = workspace.credentials.phone_number_id
    return [] if meta_id.blank?

    res = Meta::Graph.get("#{meta_id}/whatsapp_business_profile",
                          { fields: "about,address,description,email,profile_picture_url,websites,vertical" },
                          token: workspace.credentials.access_token)
    return [ "Business profile: #{res.error}" ] unless res.ok?

    profile = Array(res.body["data"]).first
    workspace.update!(meta_business_profile: profile) if profile.is_a?(Hash)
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
    workspace.update!(token_verified_at: Time.current, connection_error: nil)
  end
end
