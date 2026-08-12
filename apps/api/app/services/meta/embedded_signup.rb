module Meta
  # Turns the one-time code an Embedded Signup run hands the browser into a
  # connected workspace: exchange → verify → read the WABA → subscribe to its
  # webhooks → persist → sync.
  #
  # Every id in the request came from the customer's browser and is therefore
  # attacker-controlled. `verify_grant` is the gate that makes them safe to
  # trust: the token Meta issued has to actually grant management of the WABA
  # being claimed. Without that check anyone with a Sandesh account could POST
  # someone else's WABA id and start reading their templates.
  class EmbeddedSignup
    REQUIRED_SCOPES = %w[whatsapp_business_management whatsapp_business_messaging].freeze
    # The permission whose granular targets say which WABAs this token may
    # manage. Messaging permission targets the same set, but management is the
    # one that would expose another business's data.
    OWNERSHIP_SCOPE = "whatsapp_business_management".freeze
    WABA_FIELDS = "id,name,account_review_status,owner_business_info,timezone_id,currency".freeze

    Result = Data.define(:ok, :error) do
      def ok? = ok
    end

    def self.call(workspace:, code:, waba_id:, phone_number_id: nil)
      new(workspace:, code:, waba_id:, phone_number_id:).call
    end

    def initialize(workspace:, code:, waba_id:, phone_number_id: nil)
      @workspace = workspace
      @code = code.to_s.strip.presence
      @waba_id = waba_id.to_s.strip.presence
      @phone_number_id = phone_number_id.to_s.strip.presence
      # A failed RECONNECT must not read as "never connected" — the customer's
      # existing credentials are untouched and still sending.
      @previous_status = workspace.connection_status
    end

    def call
      return failure("WhatsApp sign-up isn't configured on this server yet.") unless Graph.configured?
      return failure("Meta didn't return a WhatsApp Business Account — start the connection again.") if @waba_id.nil?
      # Before the token exchange, and before the workspace is moved to
      # "connecting": at the cap Meta will reject this connection anyway, and
      # refusing here is the difference between one honest sentence and an
      # opaque Graph error at the end of a flow the customer already completed.
      capacity = Onboarding::Capacity.refusal(@workspace) and return failure(capacity)
      conflict = claim_conflict and return failure(conflict)

      @workspace.update!(connection_status: "connecting", connection_error: nil)

      exchange = TokenExchange.call(@code)
      return failure(exchange.error) unless exchange.ok?

      token = exchange.access_token
      grant = verify_grant(token)
      return failure(grant) if grant.is_a?(String)

      waba = Graph.get(@waba_id, { fields: WABA_FIELDS }, token:)
      return failure("Couldn't read that WhatsApp Business Account: #{waba.error}") unless waba.ok?

      # Without this subscription Meta never delivers a single webhook for the
      # customer's WABA: no inbound messages, no delivery receipts, no STOP.
      # The connection would look perfect and the inbox would stay empty.
      subscription = Graph.post("#{@waba_id}/subscribed_apps", {}, token:)
      return failure("Couldn't subscribe to this account's updates: #{subscription.error}") unless subscription.ok?

      persist!(token:, system_user_id: grant["user_id"], waba: waba.body)
      # A lifecycle callback that arrived before this connection existed named an
      # id nobody could match at the time. It is only knowable now, so the
      # backlog gets its chance the moment the id is written.
      UserRequestResolver.drain
      ConnectionSyncJob.perform_later(@workspace.id)
      Result.new(ok: true, error: nil)
    rescue ActiveRecord::RecordNotUnique
      failure("That WhatsApp number is already connected to another Sandesh workspace.")
    end

    private

    # Returns the debug_token payload, or an error string.
    def verify_grant(token)
      res = Graph.get("debug_token", { input_token: token }, token: Graph.app_token)
      return "Couldn't verify the connection with Meta: #{res.error}" unless res.ok?

      data = res.body["data"] || {}
      return "Meta rejected the connection token." unless data["is_valid"]

      missing = REQUIRED_SCOPES - Array(data["scopes"])
      if missing.any?
        return "The connection is missing permissions Sandesh needs (#{missing.to_sentence}). " \
               "Re-run the connection and accept every permission."
      end

      # Absent granular scopes means nothing proves this token manages the
      # claimed WABA. Fail closed — an unverifiable claim is not a claim.
      managed = Array(data["granular_scopes"])
        .select { |s| s["scope"] == OWNERSHIP_SCOPE }
        .flat_map { |s| Array(s["target_ids"]).map(&:to_s) }
      return "This connection doesn't grant access to that WhatsApp Business Account." unless managed.include?(@waba_id)

      data
    end

    # Meta's own uniqueness lives on ids we don't control, so the cross-tenant
    # check happens before anything is written. The unique indexes on
    # workspaces.phone_number_id and phone_numbers.meta_phone_number_id are the
    # backstop (rescued above), not the first line of defence — reaching them
    # would mean a half-finished connection attempt with a stored token.
    def claim_conflict
      if @phone_number_id &&
         (Workspace.where(phone_number_id: @phone_number_id).where.not(id: @workspace.id).exists? ||
          PhoneNumber.where(meta_phone_number_id: @phone_number_id).where.not(workspace_id: @workspace.id).exists?)
        return "That WhatsApp number is already connected to another Sandesh workspace."
      end

      if Workspace.where(waba_id: @waba_id).where.not(id: @workspace.id).exists? ||
         Waba.where(waba_id: @waba_id).where.not(workspace_id: @workspace.id).exists?
        return "That WhatsApp Business Account is already connected to another Sandesh workspace."
      end

      nil
    end

    # Dual-write: the asset-graph rows AND the legacy workspace columns, which
    # are still authoritative (docs/ASSET_GRAPH.md step 2). The graph rows go
    # first — the workspace save fires sync_default_phone_number, and that line
    # has to find a primary WABA to hang off.
    def persist!(token:, system_user_id:, waba:)
      ApplicationRecord.transaction do
        record = persist_asset_graph!(token:, system_user_id:, waba:)
        persist_legacy_columns!(token:, system_user_id:, waba:)
        # Lines that already existed (default row, earlier syncs) predate the
        # WABA row, so PhoneNumber's before_validation default never saw it.
        @workspace.phone_numbers.where(waba_id: nil).update_all(waba_id: record.id, updated_at: Time.current) if record
      end
    end

    def persist_asset_graph!(token:, system_user_id:, waba:)
      business = MetaBusiness.record!(
        workspace: @workspace,
        meta_business_id: waba.dig("owner_business_info", "id"),
        name: waba.dig("owner_business_info", "name").presence || waba["name"].presence
      )

      Waba.record_connection!(
        workspace: @workspace,
        waba_id: @waba_id,
        business: business,
        attributes: {
          name: waba["name"].presence,
          access_token: token,
          token_source: "embedded_signup",
          meta_system_user_id: system_user_id.presence,
          account_review_status: waba["account_review_status"].presence,
          currency: waba["currency"].presence,
          timezone_id: waba["timezone_id"].presence,
          connection_status: "connected",
          # connected_at / reconnected_at are Waba.record_connection!'s to set —
          # only it knows whether this row already existed, and a reconnect must
          # not overwrite the date this account first connected.
          token_verified_at: Time.current,
          # The subscribed_apps call above is the only thing that makes Meta
          # deliver a webhook for this WABA; we are only here because it worked.
          subscribed_at: Time.current
        }
      )
    end

    def persist_legacy_columns!(token:, system_user_id:, waba:)
      @workspace.update!(
        access_token: token,
        waba_id: @waba_id,
        # Embedded Signup may finish without a number (the customer registers it
        # later); keep whatever was there rather than blanking a working line.
        phone_number_id: @phone_number_id || @workspace.phone_number_id,
        meta_business_id: waba.dig("owner_business_info", "id").presence,
        meta_business_name: waba.dig("owner_business_info", "name").presence || waba["name"].presence,
        meta_system_user_id: system_user_id.presence,
        account_review_status: waba["account_review_status"].presence,
        token_source: "embedded_signup",
        connection_status: "connected",
        token_verified_at: Time.current,
        connection_error: nil,
        # A real connection overrides an earlier "explore in demo mode".
        force_mock: false,
        **workspace_connection_stamps
      )
    end

    # Same rule as Waba.stamp_connection, applied to the legacy columns the
    # dashboard still reads from: first connect sets connected_at, every later
    # run sets reconnected_at. Reconnecting after a revoked token is the most
    # common reason this method runs twice, and it is exactly the moment nobody
    # would notice the original date being destroyed.
    def workspace_connection_stamps
      return { connected_at: Time.current } if @workspace.connected_at.blank?

      { reconnected_at: Time.current }
    end

    def failure(message)
      restore = @previous_status == "connecting" ? "not_connected" : @previous_status
      @workspace.update!(connection_status: restore, connection_error: message)
      Result.new(ok: false, error: message)
    end
  end
end
