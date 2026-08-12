module Observability
  # Answers "which tenant is broken, and is it us or Meta?" for one WABA.
  #
  # Everything is computed on read from rows that already exist — no rollup
  # table, no counters to drift out of sync with the truth. The fleet is small
  # at this phase and these are indexed range scans; when that stops being true
  # the honest fix is a nightly rollup, not a counter column that lies after
  # the first backfill.
  #
  # Three sections, because they fail independently and the distinction is the
  # first thing an operator needs:
  #
  #   sends      — did Meta accept what we sent? (our side, or the customer's
  #                quality rating)
  #   webhooks   — is Meta reaching us, and how far behind are we? (their side,
  #                or our worker)
  #   connection — is the credential still good, and has it been flapping?
  class WabaHealth
    WINDOW = 24.hours
    # Above this the inbox is visibly stale to the customer, which is the point
    # at which lag stops being a statistic and becomes a support ticket.
    LAG_WARNING_SECONDS = 120
    # A blast with one in five failing is not a bad recipient list, it is a
    # broken account.
    FAILURE_RATE_WARNING = 0.2
    TRANSITION_LIMIT = 10

    def self.for(waba, now: Time.current) = new(waba, now:).call

    # The fleet view: every connected WABA, worst first. Deliberately a small
    # fixed set of full reports rather than a clever aggregate query — the
    # operator console is read by one person occasionally, not by a hot path.
    def self.fleet(now: Time.current)
      Waba.real.includes(:workspace).map { |waba| self.for(waba, now:) }
          .sort_by { |report| [ report[:healthy] ? 1 : 0, -report[:sends][:failed] ] }
    end

    def initialize(waba, now: Time.current)
      @waba = waba
      @now = now
      @since = now - WINDOW
    end

    def call
      sends = send_counts
      webhooks = webhook_stats
      connection = connection_state
      warnings = warnings_for(sends, webhooks, connection)

      {
        waba_id: @waba.id,
        meta_waba_id: @waba.waba_id,
        workspace: { id: @waba.workspace_id, name: @waba.workspace.name },
        window_hours: (WINDOW / 1.hour).to_i,
        sends:, webhooks:, connection:, warnings:,
        # Healthy means nothing to say about it. Deriving the flag from the
        # same list the operator reads keeps a green badge from ever appearing
        # above a warning.
        healthy: warnings.empty?
      }
    end

    private

    # Messages reach a WABA through the line they were sent on — the same link
    # the credentials resolve through, so a line with no WABA yet counts
    # towards nothing rather than towards the wrong account.
    def send_counts
      counts = Message.joins(:phone_number)
                      .where(phone_numbers: { waba_id: @waba.id })
                      .where(direction: "outbound", created_at: @since..@now)
                      .group(:status).count

      total = counts.values.sum
      failed = counts.fetch("failed", 0)

      {
        total:,
        sent: counts.fetch("sent", 0),
        delivered: counts.fetch("delivered", 0),
        read: counts.fetch("read", 0),
        failed:,
        # Nil, not zero: no sends is not a 0% failure rate, and rendering it as
        # one makes an idle account look healthier than a measured one.
        failure_rate: total.positive? ? (failed.to_f / total).round(3) : nil
      }
    end

    # Lag percentiles come from Postgres rather than Ruby so the whole window
    # never has to be loaded into memory.
    def webhook_stats
      scope = WebhookEvent.where(waba_id: @waba.id, created_at: @since..@now)
      measured = scope.measurable

      p50, p95, worst = measured.pick(
        Arel.sql("percentile_disc(0.5) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM (processed_at - event_at)))"),
        Arel.sql("percentile_disc(0.95) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM (processed_at - event_at)))"),
        Arel.sql("MAX(EXTRACT(EPOCH FROM (processed_at - event_at)))")
      )

      {
        received: scope.count,
        # Events Meta sent that we never finished. A number that only grows is
        # the clearest signal the worker is wedged.
        unprocessed: scope.unprocessed.count,
        measured: measured.count,
        lag_p50: p50&.round,
        lag_p95: p95&.round,
        lag_max: worst&.round
      }
    end

    def connection_state
      events = @waba.connection_events.recent_first.limit(TRANSITION_LIMIT).to_a
      losses = @waba.connection_events.losses.where(created_at: @since..@now).count

      {
        status: @waba.connection_status,
        # The reconnect, when there was one — otherwise the original connect.
        since: @waba.reconnected_at || @waba.connected_at,
        token_verified_at: @waba.token_verified_at,
        # The flap count is the whole reason the history exists: a WABA that
        # dropped and recovered three times overnight reads as "connected" now.
        losses_in_window: losses,
        recent_transitions: events.map { |e|
          { from: e.from_status, to: e.to_status, reason: e.reason, at: e.created_at }
        }
      }
    end

    def warnings_for(sends, webhooks, connection)
      [
        ("Not connected — #{connection[:status]}" unless @waba.connected?),
        ("Connection dropped #{connection[:losses_in_window]}× in the last #{(WINDOW / 1.hour).to_i}h" if connection[:losses_in_window].positive? && @waba.connected?),
        ("#{(sends[:failure_rate] * 100).round}% of sends failed" if sends[:failure_rate] && sends[:failure_rate] >= FAILURE_RATE_WARNING),
        ("Webhooks running #{webhooks[:lag_p95]}s behind at p95" if webhooks[:lag_p95] && webhooks[:lag_p95] >= LAG_WARNING_SECONDS),
        ("#{webhooks[:unprocessed]} webhook#{'s' if webhooks[:unprocessed] != 1} never finished processing" if webhooks[:unprocessed].positive?)
      ].compact
    end
  end
end
