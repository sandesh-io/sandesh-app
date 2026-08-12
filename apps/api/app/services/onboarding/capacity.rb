module Onboarding
  # Meta caps how many NEW customers one tech-provider app may onboard through
  # Embedded Signup: 10 per rolling 7 days by default, raised on demonstrated
  # usage (docs/TECH_PROVIDER.md). The cap lives at Meta and is enforced there,
  # cross-tenant, at the very END of the customer's browser flow — the failure
  # it produces is an opaque Graph error arriving after they have already
  # created a Business Portfolio, verified a phone number and granted
  # permissions. So we count the window ourselves and refuse before they start.
  #
  # Counting rules, each of which exists because getting it wrong overcharges
  # the customer a slot they can't get back:
  #
  # - Only FIRST connections count. `wabas.connected_at` is preserved across a
  #   reconnect (Waba.stamp_connection writes `reconnected_at` instead) exactly
  #   so this number stays honest — a customer whose token was revoked and
  #   restored is not a new customer.
  # - Simulated connections never count. They touch nothing at Meta.
  # - The window is app-level, not workspace-level. One Meta app serves every
  #   tenant, so the count is cross-tenant by nature — which is also why the
  #   numbers surface in the operator console and not in a tenant's dashboard.
  class Capacity
    WINDOW = 7.days
    # Meta's default for a tech provider. RESEARCH.md's older 200/7-days figure
    # did not reconfirm on 2026-07-31, so 10 stands until it is re-verified
    # against live docs. Overridable because Meta raises it per app on request,
    # and the raise is granted at Meta long before anyone edits this file.
    DEFAULT_LIMIT = 10

    Window = Data.define(:used, :limit, :window_days, :frees_at) do
      def remaining = [ limit - used, 0 ].max
      def at_cap? = remaining.zero?
    end

    def self.limit
      ENV.fetch("META_ONBOARDING_LIMIT", DEFAULT_LIMIT).to_i
    end

    # Every WABA that made its first connection inside the rolling window.
    def self.countable(now: Time.current)
      Waba.real.where(connected_at: (now - WINDOW)..now)
    end

    def self.window(now: Time.current)
      rows = countable(now:)
      oldest = rows.minimum(:connected_at)

      Window.new(
        used: rows.count,
        limit: limit,
        window_days: (WINDOW / 1.day).to_i,
        # The oldest connection in the window is the next one to leave it, so
        # that is when a slot actually reopens.
        frees_at: oldest && (oldest + WINDOW)
      )
    end

    # A reconnect is a recovery, not an onboarding. Decided from our own rows
    # only — the `waba_id` in an Embedded Signup request is attacker-controlled,
    # so it can never be the thing that grants an exemption from the cap.
    def self.consumes_slot?(workspace)
      return false if workspace.connected_at.present? # pre-asset-graph connection
      workspace.wabas.where.not(connected_at: nil).none?
    end

    # nil when the connection may proceed, otherwise the copy to show. Named for
    # what the caller does with it: `refusal(ws) and return failure(...)`.
    def self.refusal(workspace, now: Time.current)
      return nil unless consumes_slot?(workspace)

      state = window(now:)
      return nil unless state.at_cap?

      opens = state.frees_at&.strftime("%-d %b %Y")
      [
        "Sandesh has used all #{state.limit} of the new WhatsApp connections Meta allows in a " \
        "#{state.window_days}-day window.",
        opens && "The next slot opens on #{opens}.",
        "Nothing you've set up is lost — try again then, or contact support and we'll ask Meta to raise the limit."
      ].compact.join(" ")
    end
  end
end
