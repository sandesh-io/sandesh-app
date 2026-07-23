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
  end
end
