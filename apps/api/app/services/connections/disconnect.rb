module Connections
  # Customer-initiated "Disconnect WhatsApp": the deliberate counterpart to a
  # connection loss. Meta is told first (`DELETE /{waba-id}/subscribed_apps`, so
  # it stops delivering webhooks for an account we no longer serve), then the
  # credentials are cleared and the workspace is marked `disconnected`.
  #
  # Data is kept — every contact, thread, template and message stays exactly
  # where it is. Disconnecting is "stop sending on my behalf", not "delete my
  # account"; the latter is a different request with its own flow
  # (docs/TECH_PROVIDER.md). Reconnecting later lands on the same rows.
  #
  # `disconnected` is deliberately NOT `connection_lost`: one is the customer's
  # decision and needs no alarm, the other is a failure that does. Nothing
  # lifts `disconnected` except connecting again — Whatsapp::ConnectionHealth
  # and Workspace#connection_restored! only ever clear `connection_lost`, so a
  # stale probe can't drag a deliberate disconnect back to "connected".
  class Disconnect
    ALREADY = "This workspace isn't connected to WhatsApp.".freeze

    # meta_unsubscribed: did Meta accept the unsubscribe? false is not a
    # failure of this operation — see the comment on #unsubscribe.
    Result = Data.define(:ok, :error, :meta_unsubscribed) do
      def ok? = ok
    end

    def self.call(workspace) = new(workspace).call

    def initialize(workspace)
      @workspace = workspace
    end

    def call
      return Result.new(ok: false, error: ALREADY, meta_unsubscribed: false) unless disconnectable?

      unsubscribed = unsubscribe
      ApplicationRecord.transaction do
        clear_wabas!
        clear_workspace!
      end
      Result.new(ok: true, error: nil, meta_unsubscribed: unsubscribed)
    end

    private

    def disconnectable?
      @workspace.connection_status != "disconnected" &&
        (@workspace.credentials.access_token.present? || @workspace.wabas.any?)
    end

    # Best effort, and deliberately not a gate. The most common reason to press
    # Disconnect is a connection that is already broken — the token may be dead,
    # revoked, or Meta may be unreachable. Refusing to disconnect until Meta
    # agrees would trap the customer in a connection they have asked to end,
    # holding credentials they want gone. So the local disconnect always
    # happens; whether Meta was told is reported, not enforced.
    def unsubscribe
      results = @workspace.wabas.filter_map { |waba| unsubscribe_waba(waba) }
      results << unsubscribe_legacy if results.empty?
      results.compact.any? && results.compact.all?
    end

    def unsubscribe_waba(waba)
      token = waba.resolved_access_token
      return nil if token.blank? || waba.waba_id.blank? || waba.simulated?

      call_meta(waba.waba_id, token)
    end

    # A workspace connected through the legacy columns alone (docs/GO_LIVE.md's
    # ENV-credential install) has no WABA row to walk.
    def unsubscribe_legacy
      credentials = @workspace.credentials
      return nil if credentials.waba_id.blank? || credentials.access_token.blank?
      return nil if credentials.waba_id.to_s.start_with?("mock-")

      call_meta(credentials.waba_id, credentials.access_token)
    end

    def call_meta(waba_id, token)
      result = Meta::Graph.delete("#{waba_id}/subscribed_apps", {}, token:)
      unless result.ok?
        Rails.logger.warn("Connections::Disconnect: Meta refused the unsubscribe for #{waba_id}: #{result.error}")
      end
      result.ok?
    end

    def clear_wabas!
      @workspace.wabas.find_each do |waba|
        waba.update!(access_token: nil, connection_status: "disconnected", connection_error: nil,
                     token_verified_at: nil, subscribed_at: nil, disconnected_at: Time.current)
      end
    end

    # The ids stay. They are how a reconnect finds the same WABA row instead of
    # creating a second one, and they are the record of which account this
    # workspace's history belongs to. Only the credential goes.
    def clear_workspace!
      @workspace.update!(access_token: nil, connection_status: "disconnected", connection_error: nil,
                         token_verified_at: nil, disconnected_at: Time.current)
    end
  end
end
