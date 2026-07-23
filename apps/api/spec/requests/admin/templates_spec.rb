require "rails_helper"

RSpec.describe "Admin::Templates" do
  let!(:admin) { create(:admin_user) }
  let(:headers) { admin_auth_headers(admin) }

  describe "GET /admin/templates" do
    it "lists templates cross-tenant with workspace and Meta status, newest first" do
      shop_a = create(:workspace, name: "Shop A")
      shop_b = create(:workspace, name: "Shop B")
      older = create(:message_template, workspace: shop_a, name: "older_offer", created_at: 2.days.ago)
      newer = create(:message_template, workspace: shop_b, name: "newer_offer", status: "pending")

      get "/admin/templates", headers: headers
      expect(response).to have_http_status(:ok)
      body = response.parsed_body

      expect(body["templates"].map { |t| t["name"] }).to eq([ "newer_offer", "older_offer" ])
      row = body["templates"].find { |t| t["id"] == newer.id }
      expect(row).to include("status" => "pending", "category" => "MARKETING", "blocked" => false)
      expect(row["workspace"]).to eq({ "id" => shop_b.id, "name" => "Shop B" })
      expect(body["total"]).to eq(2)
    end

    it "filters by workspace, status, category and name search" do
      shop = create(:workspace)
      other = create(:workspace)
      match = create(:message_template, workspace: shop, name: "spring_sale", status: "approved")
      create(:message_template, workspace: shop, name: "welcome_note", status: "pending",
             category: "UTILITY", body: "Welcome {{1}}!")
      create(:message_template, workspace: other, name: "spring_other")

      get "/admin/templates", params: { workspace_id: shop.id, q: "spring" }, headers: headers
      expect(response.parsed_body["templates"].map { |t| t["id"] }).to eq([ match.id ])

      get "/admin/templates", params: { workspace_id: shop.id, status: "approved" }, headers: headers
      expect(response.parsed_body["templates"].map { |t| t["id"] }).to eq([ match.id ])

      get "/admin/templates", params: { workspace_id: shop.id, category: "MARKETING" }, headers: headers
      expect(response.parsed_body["templates"].map { |t| t["id"] }).to eq([ match.id ])
    end

    it "paginates" do
      create(:message_template)
      get "/admin/templates", params: { page: 2 }, headers: headers
      expect(response.parsed_body["templates"]).to eq([])
      expect(response.parsed_body["page"]).to eq(2)
    end
  end

  describe "GET /admin/templates/:id" do
    it "returns the full template with Meta verdict and block state" do
      template = create(:message_template, :blocked, status: "rejected", rejected_reason: "Too spammy")

      get "/admin/templates/#{template.id}", headers: headers
      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["body"]).to include("{{1}}")
      expect(body).to include("rejected_reason" => "Too spammy",
                              "blocked" => true, "blocked_reason" => "Misleading claims")
    end

    it "404s an unknown template" do
      get "/admin/templates/999999", headers: headers
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST /admin/templates/:id/block" do
    it "blocks with a reason and audits" do
      template = create(:message_template)

      expect {
        post "/admin/templates/#{template.id}/block", params: { reason: "Prohibited product" }, headers: headers
      }.to change(AdminAuditLog, :count).by(1)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("blocked" => true, "blocked_reason" => "Prohibited product")
      expect(template.reload.blocked?).to be true
      expect(template.status).to eq("approved") # Meta's status untouched

      log = AdminAuditLog.last
      expect(log.action).to eq("template.block")
      expect(log.target_id).to eq(template.id)
      expect(log.metadata["reason"]).to eq("Prohibited product")
    end

    it "requires a reason" do
      template = create(:message_template)

      expect {
        post "/admin/templates/#{template.id}/block", params: { reason: "  " }, headers: headers
      }.not_to change(AdminAuditLog, :count)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(template.reload.blocked?).to be false
    end

    it "keeps the original blocked_at when blocking twice" do
      template = create(:message_template)
      post "/admin/templates/#{template.id}/block", params: { reason: "First" }, headers: headers
      first_at = template.reload.blocked_at
      post "/admin/templates/#{template.id}/block", params: { reason: "Second" }, headers: headers
      expect(template.reload.blocked_at).to eq(first_at)
      expect(template.blocked_reason).to eq("Second")
    end
  end

  describe "POST /admin/templates/:id/unblock" do
    it "unblocks, clears the reason and audits" do
      template = create(:message_template, :blocked)

      expect {
        post "/admin/templates/#{template.id}/unblock", headers: headers
      }.to change(AdminAuditLog, :count).by(1)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["blocked"]).to be false
      expect(template.reload).to have_attributes(blocked_at: nil, blocked_reason: nil)
      expect(AdminAuditLog.last.action).to eq("template.unblock")
    end
  end
end
