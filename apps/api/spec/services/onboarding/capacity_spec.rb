require "rails_helper"

RSpec.describe Onboarding::Capacity do
  # Every example sets connected_at explicitly: the whole service is about
  # where a connection sits relative to the rolling window, so letting the
  # factory stamp "now" would make the interesting cases untestable.
  def connected(at:, waba_id: nil)
    create(:waba, connected_at: at, **(waba_id ? { waba_id: } : {}))
  end

  describe ".window" do
    it "counts connections inside the rolling window and ignores older ones" do
      connected(at: 2.days.ago)
      connected(at: 6.days.ago)
      connected(at: 8.days.ago)

      expect(described_class.window.used).to eq(2)
    end

    # A demo connection touches nothing at Meta, so charging a slot for one
    # would lock a real customer out over an account that does not exist.
    it "ignores simulated connections" do
      connected(at: 1.day.ago, waba_id: "mock-123")

      expect(described_class.window.used).to be_zero
    end

    # The oldest connection in the window is the next one to leave it.
    it "reports when the next slot reopens" do
      oldest = 6.days.ago
      connected(at: oldest)
      connected(at: 1.day.ago)

      expect(described_class.window.frees_at).to be_within(1.second).of(oldest + 7.days)
    end

    it "reports no reopening date when the window is empty" do
      expect(described_class.window.frees_at).to be_nil
    end

    it "never reports negative remaining capacity" do
      (described_class.limit + 2).times { connected(at: 1.day.ago) }

      window = described_class.window
      expect(window.remaining).to be_zero
      expect(window).to be_at_cap
    end

    # Meta raises the cap per app on request, and the raise lands at Meta long
    # before anyone edits this repo.
    it "honours META_ONBOARDING_LIMIT" do
      ENV["META_ONBOARDING_LIMIT"] = "25"
      expect(described_class.window.limit).to eq(25)
    ensure
      ENV.delete("META_ONBOARDING_LIMIT")
    end
  end

  describe ".consumes_slot?" do
    it "is true for a workspace that has never connected" do
      expect(described_class.consumes_slot?(create(:workspace))).to be(true)
    end

    # The reason connected_at survives a reconnect (Waba.stamp_connection):
    # a customer recovering from a revoked token is not a new customer, and
    # billing them a slot for it would punish them for our outage detection.
    it "is false for a workspace whose WABA already connected once" do
      waba = connected(at: 30.days.ago)

      expect(described_class.consumes_slot?(waba.workspace)).to be(false)
    end

    # Backfilled rows aside, the legacy workspaces column is still
    # authoritative (docs/ASSET_GRAPH.md step 3 is not done), so a
    # pre-asset-graph connection must still read as "already onboarded".
    it "is false for a workspace connected before the asset graph existed" do
      workspace = create(:workspace, connected_at: 90.days.ago)

      expect(described_class.consumes_slot?(workspace)).to be(false)
    end
  end

  describe ".refusal" do
    let(:workspace) { create(:workspace) }

    it "is nil while capacity remains" do
      connected(at: 1.day.ago)

      expect(described_class.refusal(workspace)).to be_nil
    end

    it "names the limit and the date a slot reopens once the window is full" do
      described_class.limit.times { connected(at: 5.days.ago) }

      copy = described_class.refusal(workspace)

      expect(copy).to include("#{described_class.limit} of the new WhatsApp connections")
      expect(copy).to include((5.days.ago + 7.days).strftime("%-d %b %Y"))
      expect(copy).to include("Nothing you've set up is lost")
    end

    # A reconnect must never be blocked by the cap: refusing it would strand a
    # paying customer on a dead token because unrelated tenants signed up.
    it "is nil for a reconnecting workspace even at the cap" do
      described_class.limit.times { connected(at: 1.day.ago) }
      returning = connected(at: 40.days.ago).workspace

      expect(described_class.refusal(returning)).to be_nil
    end
  end
end
