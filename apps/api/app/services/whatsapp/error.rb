module Whatsapp
  # Maps Meta Cloud API error codes to actionable copy and a retry verdict.
  # Retrying a terminal error burns attempts and can never succeed (the
  # frequency cap won't lift in seconds; a missing template won't appear);
  # not retrying a rate limit fails messages that would have delivered.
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
      133_010 => "Your WhatsApp number isn't registered on the Cloud API — register it in Meta's WhatsApp Manager.",
      190 => "Access token expired or invalid — reconnect WhatsApp in Settings."
    }.freeze

    RETRYABLE = {
      130_429 => "Rate limited by Meta — retried automatically."
    }.freeze

    # Template desync deserves more than a failed message: flag the local
    # template so the UI can prompt a re-sync.
    TEMPLATE_OUT_OF_SYNC = [ 132_000, 132_001 ].freeze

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

    def self.template_out_of_sync?(code) = TEMPLATE_OUT_OF_SYNC.include?(code.to_i)
  end
end
