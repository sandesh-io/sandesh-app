require "rails_helper"

RSpec.describe "Admin::Users" do
  let!(:admin) { create(:admin_user) }
  let(:headers) { admin_auth_headers(admin) }

  describe "GET /admin/users" do
    it "lists users cross-tenant with their workspace, newest first" do
      shop_a = create(:workspace, name: "Shop A")
      shop_b = create(:workspace, name: "Shop B")
      older = create(:user, workspace: shop_a, name: "Old Owner", created_at: 2.days.ago)
      newer = create(:user, workspace: shop_b, name: "New Owner", role: "member")

      get "/admin/users", headers: headers
      expect(response).to have_http_status(:ok)
      body = response.parsed_body

      expect(body["users"].map { |u| u["name"] }).to eq([ "New Owner", "Old Owner" ])
      row = body["users"].find { |u| u["id"] == newer.id }
      expect(row).to include("role" => "member", "disabled" => false)
      expect(row["workspace"]).to eq({ "id" => shop_b.id, "name" => "Shop B" })
      expect(body["total"]).to eq(2)
    end

    it "filters by workspace_id and searches name/email" do
      shop = create(:workspace)
      other = create(:workspace)
      match = create(:user, workspace: shop, name: "Findable Fran", email: "fran@example.com")
      create(:user, workspace: shop, name: "Someone Else", email: "else@example.com")
      create(:user, workspace: other, name: "Findable Other")

      get "/admin/users", params: { workspace_id: shop.id, q: "findable" }, headers: headers
      expect(response.parsed_body["users"].map { |u| u["id"] }).to eq([ match.id ])

      get "/admin/users", params: { q: "fran@example" }, headers: headers
      expect(response.parsed_body["users"].map { |u| u["id"] }).to eq([ match.id ])
    end

    it "paginates" do
      create(:user)
      get "/admin/users", params: { page: 2 }, headers: headers
      expect(response.parsed_body["users"]).to eq([])
      expect(response.parsed_body["page"]).to eq(2)
    end
  end

  describe "GET /admin/users/:id" do
    it "returns the profile with disabled_at" do
      user = create(:user, :disabled)
      get "/admin/users/#{user.id}", headers: headers
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("disabled" => true)
      expect(response.parsed_body["disabled_at"]).to be_present
    end

    it "404s an unknown user" do
      get "/admin/users/999999", headers: headers
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "PATCH /admin/users/:id" do
    it "changes the role and audits the change" do
      workspace = create(:workspace)
      create(:user, workspace:, role: "owner")
      member = create(:user, workspace:, role: "member")

      expect {
        patch "/admin/users/#{member.id}", params: { role: "owner" }, headers: headers
      }.to change(AdminAuditLog, :count).by(1)

      expect(response).to have_http_status(:ok)
      expect(member.reload.role).to eq("owner")
      log = AdminAuditLog.last
      expect(log.action).to eq("user.update")
      expect(log.target_id).to eq(member.id)
      expect(log.metadata.dig("changes", "role")).to eq([ "member", "owner" ])
    end

    it "writes no audit row when the role doesn't change" do
      workspace = create(:workspace)
      create(:user, workspace:, role: "owner")
      member = create(:user, workspace:, role: "member")

      expect {
        patch "/admin/users/#{member.id}", params: { role: "member" }, headers: headers
      }.not_to change(AdminAuditLog, :count)
      expect(response).to have_http_status(:ok)
    end

    it "rejects an unknown role" do
      user = create(:user)
      patch "/admin/users/#{user.id}", params: { role: "root" }, headers: headers
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "refuses to demote the last enabled owner" do
      workspace = create(:workspace)
      owner = create(:user, workspace:, role: "owner")
      create(:user, :disabled, workspace:, role: "owner") # disabled owner doesn't count

      expect {
        patch "/admin/users/#{owner.id}", params: { role: "member" }, headers: headers
      }.not_to change(AdminAuditLog, :count)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/at least one enabled owner/)
      expect(owner.reload.role).to eq("owner")
    end

    it "allows demoting an owner when another enabled owner remains" do
      workspace = create(:workspace)
      owner = create(:user, workspace:, role: "owner")
      create(:user, workspace:, role: "owner")

      patch "/admin/users/#{owner.id}", params: { role: "member" }, headers: headers
      expect(response).to have_http_status(:ok)
      expect(owner.reload.role).to eq("member")
    end
  end

  describe "disable / enable" do
    it "disables, blocks tenant login, audits, then enables" do
      workspace = create(:workspace)
      create(:user, workspace:, role: "owner")
      user = create(:user, workspace:, role: "member",
                    email: "member@example.com", password: "password1234")

      expect {
        post "/admin/users/#{user.id}/disable", headers: headers
      }.to change(AdminAuditLog, :count).by(1)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["disabled"]).to be true
      expect(AdminAuditLog.last.action).to eq("user.disable")

      post "/v1/auth/login", params: { email: "member@example.com", password: "password1234" }
      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body["error"]).to eq("This account is disabled.")

      expect {
        post "/admin/users/#{user.id}/enable", headers: headers
      }.to change(AdminAuditLog, :count).by(1)
      expect(response.parsed_body["disabled"]).to be false
      expect(AdminAuditLog.last.action).to eq("user.enable")

      post "/v1/auth/login", params: { email: "member@example.com", password: "password1234" }
      expect(response).to have_http_status(:ok)
    end

    it "403s an existing token once disabled (stateless tokens, per-request check)" do
      user = create(:user)
      other = create(:user, workspace: user.workspace, role: "owner")
      token = user.api_token
      post "/admin/users/#{user.id}/disable", headers: headers

      get "/v1/summary", headers: { "Authorization" => "Bearer #{token}" }
      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body["error"]).to eq("This account is disabled.")
    end

    it "refuses to disable the last enabled owner" do
      workspace = create(:workspace)
      owner = create(:user, workspace:, role: "owner")
      create(:user, workspace:, role: "member")

      expect {
        post "/admin/users/#{owner.id}/disable", headers: headers
      }.not_to change(AdminAuditLog, :count)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/at least one enabled owner/)
      expect(owner.reload.disabled?).to be false
    end

    it "keeps the original disabled_at when disabling twice" do
      user = create(:user, role: "member")
      create(:user, workspace: user.workspace, role: "owner")
      post "/admin/users/#{user.id}/disable", headers: headers
      first_at = user.reload.disabled_at
      post "/admin/users/#{user.id}/disable", headers: headers
      expect(user.reload.disabled_at).to eq(first_at)
    end
  end

  it "has no destroy route — block, don't delete" do
    user = create(:user)
    delete "/admin/users/#{user.id}", headers: headers
    expect(response).to have_http_status(:not_found)
    expect(User.exists?(user.id)).to be true
  end
end
