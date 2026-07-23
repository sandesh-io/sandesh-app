require "rails_helper"

RSpec.describe "Admin::Notifications" do
  let!(:admin) { create(:admin_user) }
  let(:headers) { admin_auth_headers(admin) }

  describe "GET /admin/notifications" do
    it "requires an admin token" do
      get "/admin/notifications"
      expect(response).to have_http_status(:unauthorized)
    end

    it "merges pending templates, workspace signups and user joins, newest first" do
      workspace = create(:workspace, name: "Fresh Shop", created_at: 3.days.ago)
      create(:user, workspace:, name: "New Member", created_at: 2.days.ago)
      create(:message_template, workspace:, name: "winter_sale", status: "pending", created_at: 1.day.ago)

      get "/admin/notifications", headers: headers
      expect(response).to have_http_status(:ok)
      body = response.parsed_body

      expect(body["notifications"].map { |n| n["kind"] })
        .to eq(%w[template_pending user_joined workspace_created])
      expect(body["pending_templates"]).to eq(1)

      template_item = body["notifications"].first
      expect(template_item["template"]).to include("name" => "winter_sale")
      expect(template_item["workspace"]).to include("name" => "Fresh Shop")
    end

    it "keeps old pending templates but drops old signups" do
      workspace = create(:workspace, created_at: 60.days.ago)
      create(:user, workspace:, created_at: 60.days.ago)
      create(:message_template, workspace:, status: "pending", created_at: 60.days.ago)

      get "/admin/notifications", headers: headers
      kinds = response.parsed_body["notifications"].map { |n| n["kind"] }
      expect(kinds).to eq([ "template_pending" ])
    end

    it "ignores non-pending templates" do
      create(:message_template, status: "approved", created_at: 1.hour.ago)

      get "/admin/notifications", headers: headers
      kinds = response.parsed_body["notifications"].map { |n| n["kind"] }
      expect(kinds).not_to include("template_pending")
    end
  end
end
