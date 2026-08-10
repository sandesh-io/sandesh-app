module Connections
  # The connection card, shared by GET /v1/connection, the Embedded Signup
  # endpoints and Settings. One shape so the onboarding gate, the dashboard and
  # Settings can never disagree about whether a workspace is connected.
  #
  # Never includes the access token. `has_token` is the only thing the browser
  # gets to know about it.
  module Serializer
    def self.call(workspace)
      credentials = workspace.credentials
      waba = workspace.primary_waba
      business = waba&.meta_business || workspace.meta_businesses.first
      {
        connection_state: workspace.connection_state,
        connection_status: workspace.connection_status,
        needs_onboarding: workspace.needs_onboarding?,
        token_source: workspace.token_source,
        # Two dates, two questions: when this account first connected, and when
        # it last came back after a loss. nil reconnected_at means it never
        # dropped — the common, quiet case.
        connected_at: workspace.connected_at,
        reconnected_at: workspace.reconnected_at,
        # Set only by a deliberate disconnect, so the UI can say "you turned
        # this off" rather than showing a failure the customer didn't have.
        disconnected_at: workspace.disconnected_at,
        connection_error: workspace.connection_error,
        token_verified_at: workspace.token_verified_at,

        meta_business_id: workspace.meta_business_id.to_s,
        meta_business_name: workspace.meta_business_name.to_s,
        account_review_status: workspace.account_review_status.to_s,
        waba_id: credentials.waba_id.to_s,
        business_phone_number: workspace.business_phone_number.to_s,

        # Meta's verification of the BUSINESS — a different axis from
        # account_review_status above, which is its policy review of the WABA.
        # Both are shown; neither is inferred from the other.
        business_verification_status: business&.verification_status || "unknown",
        business_verification_label: business&.verification_label || "Not checked yet",
        business_verification_action_required: business&.verification_action_required? || false,

        # Meta's daily conversation limit for the account. nil until Meta has
        # actually told us — the dashboard says "not known yet" rather than
        # inventing a number the customer would plan a campaign around.
        messaging_tier: waba&.messaging_tier,
        messaging_tier_label: waba&.messaging_tier_label,
        max_phone_numbers: waba&.max_phone_numbers,

        # Derived from the lines, never from the workspace column: the card and
        # the line table below it must not be able to disagree.
        quality_rating: workspace.derived_quality_rating,

        mode: workspace.live? ? "live" : "mock",
        force_mock: workspace.force_mock,
        # Connected, but to nothing. The UI must not offer to "go live" on a
        # fabricated token.
        simulated: workspace.simulated_connection?,
        has_token: credentials.access_token.present?,
        connection_source: Whatsapp::Credentials.source_for(workspace),

        # Which button the UI may offer. Exactly one of these is true on any
        # given server: the simulation exists only while the real flow can't run.
        embedded_signup_available: Meta::Graph.configured?,
        simulated_signup_available: Meta::MockEmbeddedSignup.available?,

        phone_numbers: workspace.phone_numbers.order(:id).map { |n| line(n) }
      }
    end

    def self.line(number)
      {
        id: number.id,
        label: number.label,
        display_phone_number: number.display_phone_number.to_s,
        meta_phone_number_id: number.meta_phone_number_id.to_s,
        purpose: number.purpose,
        quality_rating: number.quality_rating,
        meta_status: number.meta_status,
        code_verification_status: number.code_verification_status,
        # Synced from Meta but never registered on the Cloud API = visible in
        # the UI and unable to send. Worth showing, not hiding.
        registered: number.registered_at.present?
      }
    end
  end
end
