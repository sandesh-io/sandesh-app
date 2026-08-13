require "rails_helper"

RSpec.describe Meta::UserRequestResolver do
  let(:workspace) do
    create(:workspace, :live, meta_system_user_id: "sysuser-9", connection_status: "connected",
                              token_verified_at: 2.days.ago, connected_at: 2.days.ago)
  end

  def deauthorize(meta_user_id: "sysuser-9", **attrs)
    MetaUserRequest.create!(kind: "deauthorize", meta_user_id:, payload: { "user_id" => meta_user_id }, **attrs)
  end

  describe "a deauthorization that names a workspace we know" do
    it "links the request and marks the connection lost" do
      create(:user, workspace:)
      record = deauthorize

      expect(described_class.call(record)).to be(true)
      expect(record.reload.workspace).to eq(workspace)
      expect(workspace.reload.connection_status).to eq("connection_lost")
      expect(workspace.connection_error).to match(/removed from your Meta account/)
      expect(Notification.where(workspace:).pluck(:title)).to eq([ "WhatsApp connection removed" ])
    end

    # The WABA row carries its own system user id — a second WABA connected in
    # its own Embedded Signup run is the only place that id exists.
    it "matches through the asset graph too" do
      other = create(:workspace)
      create(:waba, workspace: other, waba_id: "77771", meta_system_user_id: "sysuser-graph")

      record = deauthorize(meta_user_id: "sysuser-graph")

      expect(described_class.call(record)).to be(true)
      expect(record.reload.workspace).to eq(other)
    end

    it "doesn't notify twice for a workspace already flagged lost" do
      create(:user, workspace:)
      workspace.update!(connection_status: "connection_lost", connection_error: "earlier failure")

      described_class.call(deauthorize)

      expect(Notification.count).to eq(0)
      expect(workspace.reload.connection_error).to match(/removed from your Meta account/)
    end

    # The token is per WABA but the APP is one: removing it kills every token Meta
    # ever issued us for this customer. A second WABA left reading "connected"
    # would keep sending into a dead credential.
    it "marks every connected WABA lost, not just the primary" do
      primary = create(:waba, workspace:, connection_status: "connected")
      second = create(:waba, workspace:, primary: false, connection_status: "connected")
      # Their own decision, and nothing about a removed app changes it.
      deliberate = create(:waba, workspace:, primary: false, waba_id: "77772", connection_status: "disconnected")

      described_class.call(deauthorize)

      expect(primary.reload.connection_status).to eq("connection_lost")
      expect(second.reload).to have_attributes(connection_status: "connection_lost",
                                               connection_error: described_class::LOST_COPY)
      expect(deliberate.reload.connection_status).to eq("disconnected")
    end
  end

  describe "a deauthorization that matches nobody" do
    it "leaves the receipt unlinked rather than guessing" do
      record = deauthorize(meta_user_id: "someone-else")

      expect(described_class.call(record)).to be(false)
      expect(record.reload.workspace).to be_nil
      expect(record.status).to eq("received")
    end

    # Same fail-closed rule as webhook routing: two candidates means we don't
    # know whose this is, and disconnecting the wrong customer is worse than
    # leaving a row for an operator.
    it "refuses to choose between two workspaces holding the same id" do
      workspace
      create(:workspace, meta_system_user_id: "sysuser-9")

      expect(described_class.call(deauthorize)).to be(false)
      expect(workspace.reload.connection_status).to eq("connected")
    end
  end

  describe "the backlog" do
    it "drains every request the newly known id resolves" do
      old = deauthorize(created_at: 3.days.ago)
      workspace

      expect(described_class.drain).to eq(1)
      expect(old.reload.workspace).to eq(workspace)
    end

    # The customer removed the app, then reconnected. Acting on the old callback
    # would disconnect a working connection over a token that no longer exists.
    it "links a callback older than the connection but doesn't act on it" do
      create(:user, workspace:)
      stale = deauthorize(created_at: 5.days.ago)

      described_class.drain

      expect(stale.reload.workspace).to eq(workspace)
      expect(workspace.reload.connection_status).to eq("connected")
      expect(Notification.count).to eq(0)
    end

    it "ignores requests already attached to a workspace" do
      record = deauthorize(workspace: workspace)

      expect(described_class.drain).to eq(0)
      expect(described_class.call(record)).to be(false)
    end
  end

  describe "a data deletion request" do
    it "is linked but changes no connection state" do
      workspace
      record = MetaUserRequest.open_deletion!(meta_user_id: "sysuser-9", payload: { "user_id" => "sysuser-9" })

      expect(described_class.call(record)).to be(true)
      expect(record.reload.workspace).to eq(workspace)
      expect(workspace.reload.connection_status).to eq("connected")
    end
  end
end
