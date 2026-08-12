require "rails_helper"

RSpec.describe Whatsapp::Error do
  describe ".interpret" do
    it "maps the per-user marketing frequency cap as terminal" do
      verdict = described_class.interpret(131_049, "(#131049) ...")
      expect(verdict.retryable?).to be(false)
      expect(verdict.copy).to match(/marketing limit/)
    end

    it "maps a Meta rate limit as retryable" do
      expect(described_class.interpret(130_429, "raw").retryable?).to be(true)
    end

    it "keeps Meta's own message for unmapped codes, without retrying" do
      verdict = described_class.interpret(99_999, "Something exotic")
      expect(verdict).to have_attributes(copy: "Something exotic", retryable: false)
    end

    it "flags template desync codes" do
      expect(described_class.template_out_of_sync?(132_000)).to be(true)
      expect(described_class.template_out_of_sync?(132_001)).to be(true)
      expect(described_class.template_out_of_sync?(131_049)).to be(false)
      expect(described_class.template_out_of_sync?(nil)).to be(false)
    end

    # Transcribed from Meta's live error reference, verified 2026-08-12. Listed
    # one by one rather than as a set membership check so that deleting a code
    # fails a named example instead of a count.
    it "retries every rate limit Meta documents" do
      { 4 => "app", 2 => "temporarily unavailable", 80_007 => "Business Account",
        130_429 => "Rate limited", 131_056 => "this contact", 131_000 => "unknown error" }
        .each do |code, fragment|
          verdict = described_class.interpret(code, "raw")
          expect(verdict.retryable?).to be(true), "expected #{code} to be retryable"
          expect(verdict.copy).to include(fragment)
        end
    end

    # Both lift on Meta's clock, not ours: an enforcement period is days and a
    # registration block is minutes at best. Retrying inside a job wastes every
    # attempt against a verdict that cannot change in time.
    it "treats enforcement periods as terminal, not as rate limits" do
      expect(described_class.interpret(131_064, "raw").retryable?).to be(false)
      expect(described_class.interpret(133_016, "raw").retryable?).to be(false)
      expect(described_class.terminal?(131_064)).to be(true)
      expect(described_class.terminal?(130_429)).to be(false)
    end
  end

  describe ".retry_delay" do
    it "grows with each attempt" do
      first = described_class.retry_delay(130_429, 1)
      third = described_class.retry_delay(130_429, 3)

      expect(third).to be > first
    end

    # The point of the jitter: a campaign is thousands of jobs that hit one
    # rate limit within the same second. If they share a wake-up time they hit
    # it again together, and the limit outlives itself.
    it "spreads concurrent retries across an interval instead of one instant" do
      delays = Array.new(50) { described_class.retry_delay(130_429, 2) }

      expect(delays.uniq.length).to be > 1
      expect(delays.max - delays.min).to be > 1
    end

    # Meta throttles the sender/recipient PAIR here. Coming back five seconds
    # later is the behaviour being throttled.
    it "waits far longer on a per-recipient throttle than on a throughput limit" do
      recipient = described_class.retry_delay(131_056, 1)
      throughput = described_class.retry_delay(130_429, 1)

      expect(recipient).to be >= described_class::SLOW_RETRY[131_056].to_i
      expect(recipient).to be > throughput * 4
    end

    it "never holds a job longer than the ceiling, jitter included" do
      expect(described_class.retry_delay(131_056, 20)).to be <= described_class::MAX_BACKOFF.to_i * 2
    end
  end
end
