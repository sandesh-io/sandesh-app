module Meta
  # Simulated Embedded Signup: same persistence and same follow-up sync as the
  # real thing, no Meta account required. It exists because the real flow can't
  # run until Business Verification and App Review land
  # (docs/TECH_PROVIDER.md) — and App Review itself demands a screen recording
  # of the finished integration, so the onboarding gate, the connection card
  # and ConnectionSyncJob all have to be buildable first.
  #
  # Faithful simulation, same posture as Whatsapp::MockClient: it goes through
  # Workspace's real callbacks and leaves a real default phone_numbers row, so
  # webhook routing, the inbox line filter and campaign dispatch all behave as
  # they will once a customer connects for real.
  class MockEmbeddedSignup
    # Only offered when the real flow is impossible. The moment a Meta app is
    # configured, the simulation disappears — a server that CAN connect for
    # real must never hand anyone a fabricated "connected" badge.
    def self.available? = !Graph.configured?

    def self.call(workspace:) = new(workspace).call

    def initialize(workspace)
      @workspace = workspace
    end

    def call
      return EmbeddedSignup::Result.new(ok: false, error: "Simulated sign-up is disabled — this server is connected to Meta.") unless self.class.available?

      suffix = SecureRandom.hex(4)
      ApplicationRecord.transaction { persist!(suffix) }
      ConnectionSyncJob.perform_later(@workspace.id)
      EmbeddedSignup::Result.new(ok: true, error: nil)
    end

    private

    # Same dual-write as the real flow (asset-graph rows first, so the default
    # line has a primary WABA to hang off), because the point of the simulation
    # is that every downstream path behaves exactly as it will for a customer.
    def persist!(suffix)
      business = MetaBusiness.record!(
        workspace: @workspace,
        meta_business_id: "mock-business-#{suffix}",
        name: @workspace.name
      )
      waba = Waba.record_connection!(
        workspace: @workspace,
        waba_id: "mock-waba-#{suffix}",
        business: business,
        attributes: {
          name: @workspace.name,
          access_token: "mock-token-#{suffix}",
          token_source: "embedded_signup",
          account_review_status: "APPROVED",
          connection_status: "connected",
          token_verified_at: Time.current,
          subscribed_at: Time.current
        }
      )

      @workspace.update!(
        # The fabricated token would otherwise make live? true and point every
        # send at the real Graph API. force_mock keeps Whatsapp::Client.for on
        # MockClient — the connection is a demo, the transport must agree.
        force_mock: true,
        access_token: "mock-token-#{suffix}",
        # "mock-" prefixed ids can never collide with a real Meta id, so a
        # demo workspace can't squat the unique index a real one needs.
        waba_id: "mock-waba-#{suffix}",
        phone_number_id: "mock-phone-#{suffix}",
        business_phone_number: "+61 400 #{format('%03d', SecureRandom.random_number(1000))} #{format('%03d', SecureRandom.random_number(1000))}",
        meta_business_id: "mock-business-#{suffix}",
        meta_business_name: @workspace.name,
        account_review_status: "APPROVED",
        token_source: "embedded_signup",
        connection_status: "connected",
        token_verified_at: Time.current,
        connection_error: nil,
        # Same first-connect-vs-reconnect rule as the real flow: the simulation
        # is only useful while it behaves like the thing it stands in for.
        **(@workspace.connected_at.blank? ? { connected_at: Time.current } : { reconnected_at: Time.current })
      )
      @workspace.phone_numbers.where(waba_id: nil).update_all(waba_id: waba.id, updated_at: Time.current) if waba
    end
  end
end
