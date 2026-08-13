module Connections
  # Which row records a connection status change, given the account it happened to.
  #
  # Meta issues the access token PER WABA, so "the connection" is not one thing a
  # workspace has — it is one thing per account. Two rules decide where a change
  # lands, and they are the same two rules Whatsapp::Credentials resolves tokens
  # by (docs/ASSET_GRAPH.md):
  #
  #   * The PRIMARY WABA and the legacy `workspaces` credential columns describe
  #     the same connection — step 3 of the asset-graph migration is not done, so
  #     both are still authoritative. Workspace#connection_lost! /
  #     #connection_restored! dual-write them, so the workspace owns that pair.
  #   * A SECOND WABA is its own account on its own token and moves alone.
  #     Flipping the workspace on its failure would tell a customer whose main
  #     line is fine that everything is down; leaving its own row untouched would
  #     hide the outage that actually happened.
  #
  # One home for the rule because six call sites flip a status — a rejected send
  # (Cloud API 190), the scheduled health probe, the account_update webhook, the
  # Verify button, the deauthorize callback, a reconnect — and the one that forgot
  # would stay invisible until someone went looking during an incident.
  #
  # `waba: nil` means "the connection this workspace resolves credentials
  # through": a manually configured or ENV-credentialed workspace has a token and
  # a phone number id and may have no WABA row at all (docs/GO_LIVE.md).
  module Status
    LOST = "connection_lost".freeze

    # The record that owns this account's status. Workspace and Waba expose the
    # same three members (connection_status, connection_lost!, connection_restored!)
    # precisely so callers don't have to know which one they got.
    def self.owner(workspace, waba: nil)
      waba.nil? || waba.primary? ? workspace : waba
    end

    # Is this account already in the alarm state? The question every caller with
    # a notify-once guard has to ask — and asking it of the workspace is how a
    # second WABA's outage got swallowed whenever the primary was already lost.
    def self.lost?(workspace, waba: nil) = owner(workspace, waba:).connection_status == LOST

    def self.lost!(workspace, reason, waba: nil) = owner(workspace, waba:).connection_lost!(reason)

    # Returns true when it actually lifted an alarm, so a caller can notify (or
    # stay quiet) on the transition rather than on every probe.
    #
    # Narrow on purpose, for the same reason Workspace#connection_restored! is:
    # only ever LIFT `connection_lost`. Waba#connection_restored! writes
    # "connected" unconditionally, so calling it on an account the customer
    # disconnected deliberately would reconnect it behind their back.
    def self.restored!(workspace, waba: nil)
      record = owner(workspace, waba:)
      return record.connection_restored! if record.connection_status == LOST

      # No alarm to clear, but a round trip that worked is still proof of reach.
      record.update!(token_verified_at: Time.current)
      false
    end
  end
end
