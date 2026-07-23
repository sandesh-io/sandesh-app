require "rails_helper"

RSpec.describe "Admin::AuditLogs" do
  let!(:admin) { create(:admin_user) }
  let(:headers) { admin_auth_headers(admin) }

  describe "GET /admin/audit_logs" do
    it "requires an admin token" do
      get "/admin/audit_logs"
      expect(response).to have_http_status(:unauthorized)
    end

    it "lists the trail newest first with admin identity" do
      workspace = create(:workspace, name: "Audited Shop")
      AdminAuditLog.record!(admin:, action: "workspace.suspend", target: workspace, ip: "203.0.113.9")
      AdminAuditLog.record!(admin:, action: "workspace.unsuspend", target: workspace)

      get "/admin/audit_logs", headers: headers
      expect(response).to have_http_status(:ok)
      body = response.parsed_body

      expect(body["audit_logs"].map { |l| l["action"] })
        .to eq(%w[workspace.unsuspend workspace.suspend])
      expect(body["audit_logs"].last).to include(
        "target_type" => "Workspace", "target_id" => workspace.id, "ip" => "203.0.113.9"
      )
      expect(body["audit_logs"].first["admin"]).to include("email" => admin.email)
      expect(body["total"]).to eq(2)
    end

    it "paginates" do
      AdminAuditLog.record!(admin:, action: "workspace.update")
      get "/admin/audit_logs", params: { page: 2 }, headers: headers
      expect(response.parsed_body["audit_logs"]).to eq([])
      expect(response.parsed_body["page"]).to eq(2)
    end
  end
end
