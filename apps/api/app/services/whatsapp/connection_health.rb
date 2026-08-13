module Whatsapp
  # Proactive connection-loss detection: does this workspace's stored token
  # still work, per WABA, asked before a customer's campaign asks for us.
  #
  # Meta publishes no expiry for a business integration system user token and
  # documents no revocation mechanics (docs/TECH_PROVIDER.md), so there is no
  # date to watch and no event that reliably arrives. The three existing signals
  # — Cloud API error 190 on send, a failed manual Verify, the `account_update`
  # webhook — are all reactive: by the time any of them fires, either the
  # customer pressed a button or a campaign is already failing message by
  # message. A scheduled probe is the only way to learn first.
  #
  # Two questions per WABA, because one answers what the other can't:
  #
  #   debug_token — is the token itself still valid? Authenticated with the APP
  #     token, so it answers even when the customer's token is dead, and it
  #     distinguishes "revoked" from "Meta is having a bad afternoon".
  #   a WABA node read — does the token still grant access to THIS account?
  #     A token can survive a customer removing Sandesh from their business;
  #     what dies is its reach. debug_token would still say `is_valid`.
  #
  # The bar for flagging a connection lost is positive evidence, never absence
  # of success. A timeout, a 500, a rate limit — all leave the status alone.
  # Flipping a working connection to "connection lost" because Meta blipped
  # would stop that workspace's campaigns and tell the customer to redo their
  # onboarding for nothing.
  class ConnectionHealth
    # Meta's own codes for "this token can no longer do this". 190 is the token
    # itself (expired, revoked, password changed); 200 and 10 are permission —
    # the token lives but no longer reaches this WABA, which is what a customer
    # removing the app looks like from here.
    TOKEN_ERRORS = [ 190, 200, 10 ].freeze
    # Meta does not always attach a code (some OAuth failures arrive as a bare
    # message, and older error shapes omit it). Matching the message is a
    # fallback, not the primary test — same phrasing the manual Verify already
    # keys on, kept identical so both paths make the same call.
    TOKEN_ERROR_TEXT = /expired|invalid|revok|OAuth|permission/i
    NOT_LIVE = "This workspace isn't connected to a real WhatsApp account.".freeze
    NOT_CONFIGURED = "No WhatsApp credentials to check.".freeze

    # One WABA to probe: the row when there is one, plus the id and token that
    # actually resolve for it. `waba` is nil for a workspace connected through
    # the legacy columns alone (docs/GO_LIVE.md's ENV-credential install) — it
    # has a working connection and no asset-graph row, and skipping it would
    # leave the install most likely to be live in dev unchecked.
    Target = Data.define(:waba, :waba_id, :token)

    # status: "healthy" | "lost" | "unknown". "unknown" is the honest answer to
    # a failed probe that proves nothing about the token.
    Check = Data.define(:waba_id, :status, :error) do
      def lost? = status == "lost"
      def healthy? = status == "healthy"
    end

    Result = Data.define(:ok, :checks, :error) do
      def ok? = ok
      def lost = checks.select(&:lost?)
    end

    def self.call(workspace) = new(workspace).call

    # Does this Meta::Graph failure mean the token is finished, or just that the
    # call didn't work? Public because the manual Verify button asks the same
    # question about a different endpoint, and two implementations of "is this a
    # connection loss" would eventually disagree — one flipping a status the
    # other left alone.
    def self.token_failure?(result)
      return false if result.ok?

      TOKEN_ERRORS.include?(result.error_code.to_i) ||
        (result.error_code.nil? && result.error.to_s.match?(TOKEN_ERROR_TEXT))
    end

    # Meta's own words plus what the customer can do about them. Shared for the
    # same reason as the test above: the copy a customer reads should not depend
    # on which of the two paths noticed.
    def self.token_loss_copy(detail)
      "Meta rejected this connection: #{detail.to_s.strip.presence || 'access denied'}. " \
      "Reconnect WhatsApp in Settings."
    end

    def initialize(workspace)
      @workspace = workspace
    end

    def call
      # A demo workspace has no token at Meta to debug and no account to read.
      # Probing it would report every one of them as lost.
      #
      # Deliberately NOT Workspace#live?: that resolves the PRIMARY WABA's
      # credentials only, so a workspace whose primary token is gone while a
      # second WABA still holds its own was skipped whole — the one case where a
      # probe has something to find. resolve_targets already drops simulated and
      # tokenless accounts, so nothing fabricated is reached from here.
      return Result.new(ok: true, checks: [], error: NOT_LIVE) if @workspace.force_mock?

      targets = resolve_targets
      return Result.new(ok: true, checks: [], error: NOT_CONFIGURED) if targets.empty?

      checks = targets.map { |target| probe(target) }
      Result.new(ok: checks.none?(&:lost?), checks:, error: nil)
    end

    private

    # The legacy fallback is for a workspace with NO asset-graph rows at all, not
    # for one whose rows all filtered out. A workspace holding only a simulated
    # WABA resolves its fabricated token through Whatsapp::Credentials, so
    # falling through would probe exactly the row we just decided to skip.
    def resolve_targets
      return @workspace.wabas.filter_map { |waba| target_for(waba) } if @workspace.wabas.any?

      credentials = @workspace.credentials
      return [] if credentials.access_token.blank? || credentials.waba_id.blank?
      # Same fail-closed prefix check target_for applies to a row, and for the
      # same reason: a fabricated id has nothing at Meta to answer, so probing it
      # would report a demo connection as lost (Connections::Disconnect keys on
      # this prefix identically).
      return [] if credentials.waba_id.to_s.start_with?(Waba::SIMULATED_PREFIX)

      [ Target.new(waba: nil, waba_id: credentials.waba_id, token: credentials.access_token) ]
    end

    def target_for(waba)
      token = waba.resolved_access_token
      return nil if token.blank? || waba.waba_id.blank?
      # Fabricated by Meta::MockEmbeddedSignup — no Meta id carries that prefix,
      # so there is nothing on the other end to answer.
      return nil if waba.simulated?

      Target.new(waba:, waba_id: waba.waba_id, token:)
    end

    def probe(target)
      verdict = token_verdict(target) || reach_verdict(target)
      stamp_checked(target)

      case verdict&.first
      when :lost then record_loss(target, verdict.last)
      when :unknown then Check.new(waba_id: target.waba_id, status: "unknown", error: verdict.last)
      else record_health(target)
      end
    end

    # Returns nil when the token checks out, [:lost, reason] when Meta says it
    # doesn't, [:unknown, detail] when the question couldn't be asked. Skipped
    # entirely on a server with no Meta app configured: debug_token needs the
    # app token, and without it the node read below is the whole probe.
    def token_verdict(target)
      return nil unless Meta::Graph.configured?

      res = Meta::Graph.get("debug_token", { input_token: target.token }, token: Meta::Graph.app_token)
      return [ :unknown, "Couldn't check the token with Meta: #{res.error}" ] unless res.ok?

      data = res.body["data"] || {}
      return nil if data["is_valid"]

      [ :lost, data.dig("error", "message").presence ||
        "Meta no longer accepts this connection's access token. Reconnect WhatsApp in Settings." ]
    end

    # The cheapest read that proves reach: the WABA's own id. Deliberately not
    # `fields=` anything richer — an unrecognised field name fails the whole
    # call with error 100, which this probe would then have to tell apart from a
    # real permission failure.
    def reach_verdict(target)
      res = Meta::Graph.get(target.waba_id, { fields: "id" }, token: target.token)
      return nil if res.ok?

      return [ :lost, self.class.token_loss_copy(res.error) ] if self.class.token_failure?(res)

      [ :unknown, res.error ]
    end

    # Which row a status change lands on is Connections::Status' rule, not this
    # probe's — the send path, the account webhook and the Verify button all have
    # to agree with it.
    def record_loss(target, reason)
      already_lost = Connections::Status.lost?(@workspace, waba: target.waba)
      Connections::Status.lost!(@workspace, reason, waba: target.waba)
      notify(target, reason) unless already_lost
      Check.new(waba_id: target.waba_id, status: "lost", error: reason)
    end

    def record_health(target)
      Connections::Status.restored!(@workspace, waba: target.waba)
      Check.new(waba_id: target.waba_id, status: "healthy", error: nil)
    end

    def stamp_checked(target) = target.waba&.update_columns(token_checked_at: Time.current, updated_at: Time.current)

    # Once per transition, not once per probe: a daily job on a workspace nobody
    # is watching would otherwise pile up an unread notification a day until
    # someone reconnects.
    def notify(target, reason)
      label = target.waba&.name.presence
      Notification.broadcast(
        workspace: @workspace,
        kind: "system",
        title: "WhatsApp connection lost",
        body: [ label && "#{label}:", reason, "Messages won't send until you reconnect." ].compact.join(" "),
        link: "/settings"
      )
    rescue StandardError => e
      # A bookkeeping failure must not abort the sweep — the next workspace's
      # dead token is still worth finding.
      Rails.logger.error("Whatsapp::ConnectionHealth: couldn't notify workspace #{@workspace.id}: #{e.class}")
    end
  end
end
