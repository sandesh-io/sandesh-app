require "rails_helper"

# Meta issues the access token per WABA, so a connection status belongs to an
# ACCOUNT, not to a tenant. This is the one place that decides which row records
# a change — six call sites depend on it agreeing with itself.
RSpec.describe Connections::Status do
  let(:workspace) { create(:workspace, :live, connection_status: "connected") }

  describe "the primary WABA and the legacy workspace columns" do
    let!(:primary) { create(:waba, workspace:, connection_status: "connected") }

    it "are owned by the workspace, which dual-writes both" do
      described_class.lost!(workspace, "token revoked", waba: primary)

      expect(workspace.reload.connection_status).to eq("connection_lost")
      expect(primary.reload.connection_status).to eq("connection_lost")
    end

    # docs/GO_LIVE.md's ENV-credential install: a real connection with no
    # asset-graph row at all.
    it "answer for a workspace with no WABA row when none is named" do
      described_class.lost!(workspace, "token revoked")

      expect(workspace.reload.connection_status).to eq("connection_lost")
    end

    it "lift together on a restore" do
      described_class.lost!(workspace, "token revoked", waba: primary)

      expect(described_class.restored!(workspace, waba: primary)).to be_truthy
      expect(workspace.reload.connection_status).to eq("connected")
      expect(primary.reload.connection_status).to eq("connected")
    end
  end

  describe "a second WABA" do
    let!(:primary) { create(:waba, workspace:, connection_status: "connected") }
    let(:second) { create(:waba, workspace:, primary: false, connection_status: "connected") }

    # Flipping the workspace on a second account's failure would tell a customer
    # whose main line is fine that everything is down.
    it "moves alone, leaving the workspace and the primary WABA connected" do
      described_class.lost!(workspace, "second token revoked", waba: second)

      expect(second.reload).to have_attributes(connection_status: "connection_lost",
                                               connection_error: "second token revoked")
      expect(primary.reload.connection_status).to eq("connected")
      expect(workspace.reload.connection_status).to eq("connected")
    end

    # The notify-once guard reads this. Asked of the workspace, a second WABA's
    # outage was swallowed entirely whenever the primary was already lost.
    it "reports its own alarm state, not the workspace's" do
      workspace.connection_lost!("primary died")

      expect(described_class.lost?(workspace, waba: second)).to be(false)
      expect(described_class.lost?(workspace, waba: primary)).to be(true)
      expect(described_class.lost?(workspace)).to be(true)
    end

    it "clears its own alarm on a restore without touching the workspace" do
      workspace.connection_lost!("primary died")
      described_class.lost!(workspace, "second token revoked", waba: second)

      expect(described_class.restored!(workspace, waba: second)).to be_truthy
      expect(second.reload.connection_status).to eq("connected")
      expect(workspace.reload.connection_status).to eq("connection_lost")
    end
  end

  # `disconnected` is the customer's own decision and nothing may lift it —
  # Waba#connection_restored! writes "connected" unconditionally, so the narrowing
  # has to live here.
  describe "an account the customer disconnected on purpose" do
    let(:second) { create(:waba, workspace:, primary: false, connection_status: "disconnected") }

    it "is not reconnected behind their back, but is credited with the round trip" do
      expect(described_class.restored!(workspace, waba: second)).to be(false)

      expect(second.reload.connection_status).to eq("disconnected")
      expect(second.token_verified_at).to be_present
    end
  end
end
