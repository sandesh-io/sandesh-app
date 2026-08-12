module Whatsapp
  # Maps Meta Cloud API error codes to actionable copy, a retry verdict and how
  # long to wait before retrying. Retrying a terminal error burns attempts and
  # can never succeed (the frequency cap won't lift in seconds; a missing
  # template won't appear); not retrying a rate limit fails messages that would
  # have delivered.
  #
  # Every code below is transcribed from Meta's live error reference
  # (developers.facebook.com/docs/whatsapp/cloud-api/support/error-codes),
  # verified 2026-08-12. Nothing here may be added from memory: a wrong code is
  # invisible until the exact failure it was meant to handle arrives in
  # production, which is the worst possible moment to discover it.
  module Error
    Verdict = Data.define(:copy, :retryable) do
      def retryable? = retryable
    end

    TERMINAL = {
      131_049 => "Meta's per-user marketing limit reached for this recipient — they've had too many marketing messages today (across all businesses). Not a delivery failure worth retrying.",
      131_047 => "More than 24 hours since this contact's last reply — Meta requires a re-engagement template.",
      131_026 => "Undeliverable — this number may not be on WhatsApp, or hasn't accepted WhatsApp's terms.",
      132_000 => "Template parameter count doesn't match what Meta approved — re-sync your templates.",
      132_001 => "This template doesn't exist on Meta for this language — sync your templates before sending.",
      131_048 => "Sending paused by Meta over spam-rate limits on this number — slow down and check your quality rating.",
      # Documented as lifting only after an enforcement period, which is days,
      # not seconds. Retrying inside the job would waste every attempt.
      131_064 => "Meta has restricted this number after repeated template classification violations. Sending resumes when the enforcement period ends — review your template categories.",
      133_010 => "Your WhatsApp number isn't registered on the Cloud API — register it in Meta's WhatsApp Manager.",
      # Registration path rather than the send path, but it reaches the same
      # interpreter through Whatsapp::NumberRegistration.
      133_016 => "Too many registration attempts on this number in a short period — Meta has blocked further attempts for now. Wait before trying again.",
      190 => "Access token expired or invalid — reconnect WhatsApp in Settings."
    }.freeze

    RETRYABLE = {
      # "The app has reached its API call rate limit." App-wide, so it affects
      # every tenant at once — the jitter below is what stops them retrying in
      # a single wave.
      4 => "Rate limited by Meta across the app — retried automatically.",
      # "Temporary due to downtime or due to being overloaded."
      2 => "WhatsApp is temporarily unavailable — retried automatically.",
      # "The WhatsApp Business Account has reached its rate limit."
      80_007 => "This WhatsApp Business Account hit its rate limit — retried automatically.",
      # "Cloud API message throughput has been reached."
      130_429 => "Rate limited by Meta — retried automatically.",
      # "Too many messages sent from the sender phone number to the same
      # recipient phone number in a short period." Per-pair, so a short retry
      # walks straight back into it — see SLOW_RETRY.
      131_056 => "Too many messages to this contact in a short period — retried automatically after a pause.",
      # "Message failed to send due to an unknown error." Meta's own guidance
      # is "Try again."
      131_000 => "WhatsApp hit an unknown error sending this — retried automatically."
    }.freeze

    # Template desync deserves more than a failed message: flag the local
    # template so the UI can prompt a re-sync.
    TEMPLATE_OUT_OF_SYNC = [ 132_000, 132_001 ].freeze

    # First retry waits this long, doubling per attempt.
    BASE_BACKOFF = 5.seconds
    # A per-recipient throttle is not measured in seconds. Retrying the same
    # pair five seconds later is the behaviour Meta is throttling.
    SLOW_RETRY = { 131_056 => 2.minutes }.freeze
    # Past this the campaign is better off recording the failure than holding a
    # job for half an hour.
    MAX_BACKOFF = 15.minutes

    def self.interpret(code, fallback_message)
      code = code.to_i
      if TERMINAL.key?(code)
        Verdict.new(copy: TERMINAL[code], retryable: false)
      elsif RETRYABLE.key?(code)
        Verdict.new(copy: RETRYABLE[code], retryable: true)
      else
        # Unmapped codes keep Meta's own message and don't retry — a blind
        # retry against an unknown failure mostly duplicates spend.
        Verdict.new(copy: fallback_message.presence || "WhatsApp send failed (code #{code}).", retryable: false)
      end
    end

    def self.terminal?(code) = TERMINAL.key?(code.to_i)

    def self.template_out_of_sync?(code) = TEMPLATE_OUT_OF_SYNC.include?(code.to_i)

    # Seconds to wait before attempt number `executions + 1`.
    #
    # The jitter is the point, not decoration. A campaign is thousands of jobs
    # that hit one WABA-wide rate limit within the same second; a fixed or
    # narrowly-jittered backoff wakes them all together and they hit it again,
    # which is how a rate limit turns into a retry storm that outlives the
    # limit itself. Rails' :polynomially_longer jitters by 15% of the delay —
    # 0.15s of spread on the first retry, which for a thousand jobs is no
    # spread at all. This spreads them across a full interval instead.
    def self.retry_delay(code, executions, random: Random)
      base = SLOW_RETRY.fetch(code.to_i, BASE_BACKOFF).to_i
      window = [ base * (2**[ executions.to_i - 1, 0 ].max), MAX_BACKOFF.to_i ].min

      window + random.rand(window)
    end
  end
end
