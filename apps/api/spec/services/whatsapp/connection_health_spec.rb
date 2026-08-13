require "rails_helper"

RSpec.describe Whatsapp::ConnectionHealth do
  let(:workspace) do
    create(:workspace, :live, waba_id: "9001", phone_number_id: "555001", access_token: "ws-secret",
                              connection_status: "connected")
  end
  let(:debug_endpoint) { %r{graph\.facebook\.com/v25\.0/debug_token} }
  let(:waba_endpoint) { "https://graph.facebook.com/v25.0/9001?fields=id" }

  def stub_debug(valid:, message: nil)
    stub_request(:get, debug_endpoint)
      .to_return(status: 200, body: { data: { is_valid: valid, error: message && { message: } }.compact }.to_json)
  end

  # debug_token needs the app token; without a Meta app on this server the probe
  # is the node read alone. Configured by default here so both halves run.
  before do
    allow(Meta::Graph).to receive(:configured?).and_return(true)
    allow(Meta::Graph).to receive(:app_token).and_return("app-id|app-secret")
  end

  describe "a token that still works" do
    it "records the check and leaves the workspace connected" do
      stub_debug(valid: true)
      stub_request(:get, waba_endpoint).to_return(status: 200, body: { id: "9001" }.to_json)

      result = described_class.call(workspace)

      expect(result.ok?).to be(true)
      expect(result.checks.map(&:status)).to eq([ "healthy" ])
      expect(workspace.reload.connection_status).to eq("connected")
      expect(workspace.token_verified_at).to be_present
    end

    it "clears a connection_lost the customer already fixed" do
      waba = create(:waba, workspace:, waba_id: "9001", connection_status: "connection_lost",
                           connection_error: "old failure")
      workspace.update!(connection_status: "connection_lost", connection_error: "old failure")
      stub_debug(valid: true)
      stub_request(:get, waba_endpoint).to_return(status: 200, body: { id: "9001" }.to_json)

      described_class.call(workspace.reload)

      expect(workspace.reload).to have_attributes(connection_status: "connected", connection_error: nil)
      expect(waba.reload).to have_attributes(connection_status: "connected", connection_error: nil)
      expect(waba.token_checked_at).to be_present
    end
  end

  describe "a token Meta no longer accepts" do
    before { create(:waba, workspace:, waba_id: "9001", access_token: "waba-secret") }

    it "flags the connection lost and notifies the workspace" do
      create(:user, workspace:)
      stub_debug(valid: false, message: "Session has expired.")

      result = described_class.call(workspace)

      expect(result.ok?).to be(false)
      expect(result.lost.map(&:waba_id)).to eq([ "9001" ])
      expect(workspace.reload.connection_status).to eq("connection_lost")
      expect(workspace.connection_error).to eq("Session has expired.")
      # Credentials stay put — reconnecting must not cost the customer anything.
      expect(workspace.access_token).to eq("ws-secret")
      expect(Notification.where(workspace:, kind: "system").pluck(:title)).to eq([ "WhatsApp connection lost" ])
    end

    it "notifies once per transition, not once per probe" do
      create(:user, workspace:)
      stub_debug(valid: false, message: "Session has expired.")

      2.times { described_class.call(workspace.reload) }

      expect(Notification.where(workspace:).count).to eq(1)
    end
  end

  describe "a token that is valid but no longer reaches the account" do
    # What removing Sandesh from the business looks like from here: the token
    # itself lives, its reach doesn't. debug_token alone would miss it.
    it "is a connection loss, not a healthy check" do
      stub_debug(valid: true)
      stub_request(:get, waba_endpoint)
        .to_return(status: 400, body: { error: { message: "Permissions error", code: 200 } }.to_json)

      result = described_class.call(workspace)

      expect(result.ok?).to be(false)
      expect(workspace.reload.connection_status).to eq("connection_lost")
      expect(workspace.connection_error).to match(/Permissions error/)
    end
  end

  describe "a probe that proves nothing" do
    # The whole reason this service exists is to move a status. Moving it on
    # Meta having a bad afternoon would stop a working customer's campaigns and
    # send them back through onboarding for nothing.
    it "leaves a connected workspace alone when Meta times out" do
      stub_debug(valid: true)
      stub_request(:get, waba_endpoint).to_timeout

      result = described_class.call(workspace)

      expect(result.checks.map(&:status)).to eq([ "unknown" ])
      expect(result.ok?).to be(true)
      expect(workspace.reload.connection_status).to eq("connected")
      expect(Notification.count).to eq(0)
    end

    it "leaves it alone on a rate limit too" do
      stub_debug(valid: true)
      stub_request(:get, waba_endpoint)
        .to_return(status: 429, body: { error: { message: "Too many calls", code: 4 } }.to_json)

      expect(described_class.call(workspace).checks.map(&:status)).to eq([ "unknown" ])
      expect(workspace.reload.connection_status).to eq("connected")
    end

    it "doesn't trust a failed debug_token on its own" do
      stub_request(:get, debug_endpoint).to_return(status: 500, body: "{}")
      stub_request(:get, waba_endpoint).to_return(status: 200, body: { id: "9001" }.to_json)

      # debug_token unavailable is unknown; the node read still answers, and a
      # successful one is proof enough.
      expect(described_class.call(workspace).checks.map(&:status)).to eq([ "unknown" ])
    end
  end

  describe "a second WABA" do
    let!(:primary) { create(:waba, workspace:, waba_id: "9001", access_token: "primary-secret") }
    let!(:second) { create(:waba, workspace:, waba_id: "9002", access_token: "second-secret", primary: false) }

    it "moves alone when its own token dies" do
      stub_request(:get, debug_endpoint).with(query: hash_including(input_token: "primary-secret"))
        .to_return(status: 200, body: { data: { is_valid: true } }.to_json)
      stub_request(:get, debug_endpoint).with(query: hash_including(input_token: "second-secret"))
        .to_return(status: 200, body: { data: { is_valid: false } }.to_json)
      stub_request(:get, "https://graph.facebook.com/v25.0/9001?fields=id")
        .to_return(status: 200, body: { id: "9001" }.to_json)

      result = described_class.call(workspace)

      expect(result.checks.map { |c| [ c.waba_id, c.status ] }).to contain_exactly([ "9001", "healthy" ], [ "9002", "lost" ])
      expect(second.reload.connection_status).to eq("connection_lost")
      # The customer's main account is fine; saying otherwise would stop
      # campaigns that would have delivered.
      expect(primary.reload.connection_status).to eq("connected")
      expect(workspace.reload.connection_status).to eq("connected")
    end
  end

  describe "workspaces with nothing to probe" do
    it "skips a workspace with no credentials anywhere without opening a socket" do
      mock_workspace = create(:workspace)

      result = described_class.call(mock_workspace)

      expect(result.ok?).to be(true)
      expect(result.checks).to be_empty
      expect(result.error).to eq(described_class::NOT_CONFIGURED)
    end

    it "skips a workspace pinned to demo mode" do
      demo = create(:workspace, :live, force_mock: true)
      create(:waba, workspace: demo, waba_id: "9001", access_token: "secret")

      result = described_class.call(demo)

      expect(result.error).to eq(described_class::NOT_LIVE)
      expect(result.checks).to be_empty
    end

    # Regression: gated on Workspace#live?, this workspace was skipped whole —
    # live? resolves the PRIMARY WABA's credentials, and the one account with a
    # usable token was the one the probe existed to check.
    it "still probes a second WABA when the primary WABA's token is gone" do
      workspace.update!(access_token: nil)
      create(:waba, workspace:, waba_id: "9001", access_token: nil)
      create(:waba, workspace:, waba_id: "9002", access_token: "second-secret", primary: false)
      stub_request(:get, debug_endpoint).with(query: hash_including(input_token: "second-secret"))
        .to_return(status: 200, body: { data: { is_valid: true } }.to_json)
      stub_request(:get, "https://graph.facebook.com/v25.0/9002?fields=id")
        .to_return(status: 200, body: { id: "9002" }.to_json)

      result = described_class.call(workspace.reload)

      expect(workspace.live?).to be(false) # the workspace-level answer, still "mock"
      expect(result.checks.map { |c| [ c.waba_id, c.status ] }).to eq([ [ "9002", "healthy" ] ])
    end

    # The fabricated token resolves through Whatsapp::Credentials, so a service
    # that fell back to the legacy columns here would probe the very row it had
    # just decided to skip.
    it "skips a WABA row Meta::MockEmbeddedSignup fabricated without falling back" do
      create(:waba, workspace:, waba_id: "mock-9001", access_token: "mock-token")

      expect(described_class.call(workspace).checks).to be_empty
    end
  end

  describe "a server with no Meta app configured" do
    before { allow(Meta::Graph).to receive(:configured?).and_return(false) }

    it "falls back to the node read alone" do
      stub_request(:get, waba_endpoint).to_return(status: 200, body: { id: "9001" }.to_json)

      expect(described_class.call(workspace).checks.map(&:status)).to eq([ "healthy" ])
      expect(a_request(:get, debug_endpoint)).not_to have_been_made
    end
  end
end
