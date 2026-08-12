require "rails_helper"

RSpec.describe "Admin::Workspaces" do
  let!(:admin) { create(:admin_user) }
  let(:headers) { admin_auth_headers(admin) }

  describe "GET /admin/workspaces" do
    it "lists every workspace with derived counts, newest first" do
      older = create(:workspace, name: "Older Shop", created_at: 2.days.ago)
      newer = create(:workspace, name: "Newer Shop")
      user = create(:user, workspace: older)
      create_list(:contact, 2, workspace: older)
      create(:campaign, workspace: older)

      get "/admin/workspaces", headers: headers
      expect(response).to have_http_status(:ok)
      body = response.parsed_body

      expect(body["workspaces"].map { |w| w["name"] }).to eq([ "Newer Shop", "Older Shop" ])
      row = body["workspaces"].find { |w| w["id"] == older.id }
      expect(row).to include("users" => 1, "contacts" => 2, "campaigns" => 1, "suspended" => false)
      expect(body["total"]).to eq(2)
      expect(body["stats"]).to include("workspaces" => 2, "contacts" => 2, "campaigns" => 1)
    end

    it "flags live and suspended workspaces" do
      live = create(:workspace, :live)
      suspended = create(:workspace, suspended_at: 1.hour.ago)

      get "/admin/workspaces", headers: headers
      rows = response.parsed_body["workspaces"].index_by { |w| w["id"] }
      expect(rows[live.id]["live"]).to be true
      expect(rows[suspended.id]["suspended"]).to be true
      expect(response.parsed_body["stats"]).to include("live" => 1, "suspended" => 1)
    end

    it "paginates" do
      create(:workspace)
      get "/admin/workspaces", params: { page: 2 }, headers: headers
      expect(response.parsed_body["workspaces"]).to eq([])
      expect(response.parsed_body["page"]).to eq(2)
    end
  end

  describe "GET /admin/workspaces/:id" do
    it "returns users, connection fields and volume" do
      workspace = create(:workspace, :live)
      user = create(:user, workspace:, name: "Owner One")
      create(:message, workspace:, contact: create(:contact, workspace:))

      get "/admin/workspaces/#{workspace.id}", headers: headers
      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["users"].map { |u| u["name"] }).to eq([ "Owner One" ])
      expect(body["connection"]["phone_number_id"]).to eq(workspace.phone_number_id)
      expect(body["volume"]).to include("messages" => 1, "contacts" => 1)
      expect(body["live"]).to be true
    end

    # One report per WABA, not per workspace: a workspace holding two accounts
    # can have one healthy and one dead, and a single verdict would hide it.
    it "returns one health report per WhatsApp Business Account" do
      workspace = create(:workspace)
      good = create(:waba, workspace:, connection_status: "connected")
      bad = create(:waba, workspace:, primary: false, connection_status: "connection_lost")

      get "/admin/workspaces/#{workspace.id}", headers: headers
      health = response.parsed_body["health"]

      expect(health.map { |h| h["waba_id"] }).to contain_exactly(good.id, bad.id)
      expect(health.find { |h| h["waba_id"] == good.id }["healthy"]).to be(true)
      expect(health.find { |h| h["waba_id"] == bad.id }["healthy"]).to be(false)
    end

    it "404s an unknown workspace" do
      get "/admin/workspaces/999999", headers: headers
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "PATCH /admin/workspaces/:id" do
    it "toggles force_mock and audits" do
      workspace = create(:workspace, :live)

      expect {
        patch "/admin/workspaces/#{workspace.id}", params: { force_mock: true }, headers: headers
      }.to change(AdminAuditLog, :count).by(1)

      expect(response).to have_http_status(:ok)
      expect(workspace.reload.force_mock).to be true
      expect(response.parsed_body["live"]).to be false

      log = AdminAuditLog.last
      expect(log.admin_user).to eq(admin)
      expect(log.action).to eq("workspace.update")
      expect(log.target_type).to eq("Workspace")
      expect(log.target_id).to eq(workspace.id)
      expect(log.metadata.dig("changes", "force_mock")).to eq([ false, true ])
    end
  end

  describe "suspend / unsuspend" do
    let!(:workspace) { create(:workspace) }
    let!(:user) { create(:user, workspace:, email: "tenant@example.com", password: "password1234") }

    it "suspends, blocks tenant login, then unsuspends" do
      expect {
        post "/admin/workspaces/#{workspace.id}/suspend", headers: headers
      }.to change(AdminAuditLog, :count).by(1)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["suspended"]).to be true
      expect(AdminAuditLog.last.action).to eq("workspace.suspend")

      post "/v1/auth/login", params: { email: "tenant@example.com", password: "password1234" }
      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body["error"]).to match(/suspended/)

      expect {
        post "/admin/workspaces/#{workspace.id}/unsuspend", headers: headers
      }.to change(AdminAuditLog, :count).by(1)
      expect(response.parsed_body["suspended"]).to be false
      expect(AdminAuditLog.last.action).to eq("workspace.unsuspend")

      post "/v1/auth/login", params: { email: "tenant@example.com", password: "password1234" }
      expect(response).to have_http_status(:ok)
    end

    it "keeps the original suspended_at when suspending twice" do
      post "/admin/workspaces/#{workspace.id}/suspend", headers: headers
      first_at = workspace.reload.suspended_at
      post "/admin/workspaces/#{workspace.id}/suspend", headers: headers
      expect(workspace.reload.suspended_at).to eq(first_at)
    end

    it "403s existing tenant tokens once suspended (stateless tokens, per-request check)" do
      token = user.api_token
      post "/admin/workspaces/#{workspace.id}/suspend", headers: headers

      get "/v1/summary", headers: { "Authorization" => "Bearer #{token}" }
      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body["error"]).to eq("This workspace is suspended.")
    end

    it "blocks invite acceptance into a suspended workspace" do
      invite = workspace.invitations.create!(email: "newbie@example.com", role: "member", invited_by: user)
      post "/admin/workspaces/#{workspace.id}/suspend", headers: headers

      post "/v1/invite/#{invite.token}/accept", params: { name: "Newbie", password: "password1234" }
      expect(response).to have_http_status(:forbidden)
      expect(User.exists?(email: "newbie@example.com")).to be false
    end
  end

  describe "DELETE /admin/workspaces/:id" do
    it "audits before deleting, capturing name and id" do
      workspace = create(:workspace, name: "Doomed Pty Ltd")
      create(:user, workspace:)

      expect {
        delete "/admin/workspaces/#{workspace.id}", headers: headers
      }.to change(Workspace, :count).by(-1).and change(AdminAuditLog, :count).by(1)

      expect(response).to have_http_status(:no_content)
      log = AdminAuditLog.last
      expect(log.action).to eq("workspace.destroy")
      expect(log.metadata).to include("name" => "Doomed Pty Ltd", "id" => workspace.id)
    end

    it "destroys a workspace with campaigns, templates and messages (regression: cascade order)" do
      workspace = create(:workspace)
      campaign = create(:campaign, workspace:)
      contact = create(:contact, workspace:)
      create(:message, workspace:, contact:, campaign:)

      delete "/admin/workspaces/#{workspace.id}", headers: admin_auth_headers(admin)
      expect(response).to have_http_status(:no_content)
      expect(Workspace.exists?(workspace.id)).to be false
      expect(AdminAuditLog.last.action).to eq("workspace.destroy")
    end

    it "forbids staff admins and writes no audit row" do
      staff = create(:admin_user, role: "staff")
      workspace = create(:workspace)

      expect {
        delete "/admin/workspaces/#{workspace.id}", headers: admin_auth_headers(staff)
      }.not_to change(AdminAuditLog, :count)

      expect(response).to have_http_status(:forbidden)
      expect(Workspace.exists?(workspace.id)).to be true
    end
  end
end
