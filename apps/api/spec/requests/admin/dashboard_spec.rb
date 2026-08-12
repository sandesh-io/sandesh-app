require "rails_helper"

RSpec.describe "Admin::Dashboard" do
  let!(:admin) { create(:admin_user) }
  let(:headers) { admin_auth_headers(admin) }

  describe "GET /admin/dashboard" do
    it "requires an admin token" do
      get "/admin/dashboard"
      expect(response).to have_http_status(:unauthorized)
    end

    it "returns platform stats including pending templates" do
      workspace = create(:workspace)
      create(:workspace, :live, suspended_at: 1.hour.ago)
      create(:user, workspace:)
      create(:contact, workspace:)
      create(:campaign, workspace:)
      create(:message_template, workspace:, status: "pending")
      create(:message_template, workspace:, status: "approved")

      get "/admin/dashboard", headers: headers
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["stats"]).to include(
        "workspaces" => 2, "live" => 1, "suspended" => 1,
        "users" => 1, "contacts" => 1, "campaigns" => 1,
        "pending_templates" => 1
      )
    end

    it "returns a zero-filled 30-day onboarding series, oldest first" do
      workspace = create(:workspace, created_at: 2.days.ago)
      create(:user, workspace:, created_at: 2.days.ago)
      create(:user, workspace:)
      create(:workspace, created_at: 60.days.ago) # outside the window

      get "/admin/dashboard", headers: headers
      series = response.parsed_body["onboarding"]

      expect(series.length).to eq(30)
      expect(series.map { |p| p["date"] }).to eq(series.map { |p| p["date"] }.sort)
      expect(series.last["date"]).to eq(Date.current.iso8601)

      two_days_ago = series.find { |p| p["date"] == 2.days.ago.to_date.iso8601 }
      expect(two_days_ago).to include("workspaces" => 1, "users" => 1)
      expect(series.sum { |p| p["workspaces"] }).to eq(1)
      expect(series.sum { |p| p["users"] }).to eq(2)
    end

    # Meta's onboarding cap is an app-level budget shared by every tenant, so
    # the operator console is the only place it can be seen whole — and the
    # only place anyone can act on it by asking Meta to raise it.
    it "reports the rolling onboarding window against Meta's cap" do
      create(:waba, connected_at: 2.days.ago)
      create(:waba, connected_at: 20.days.ago)     # outside the window
      create(:waba, connected_at: 1.day.ago, waba_id: "mock-abc") # never reached Meta

      get "/admin/dashboard", headers: headers
      capacity = response.parsed_body["onboarding_capacity"]

      expect(capacity).to include(
        "used" => 1, "limit" => Onboarding::Capacity::DEFAULT_LIMIT,
        "remaining" => Onboarding::Capacity::DEFAULT_LIMIT - 1,
        "window_days" => 7, "at_cap" => false
      )
      expect(Time.zone.parse(capacity["frees_at"])).to be_within(1.second).of(2.days.ago + 7.days)
    end

    # "Which tenant is broken" is the first question in production. A list that
    # includes healthy tenants is a list nobody reads, so healthy accounts are
    # absent rather than green.
    it "lists only the accounts with something wrong" do
      healthy = create(:waba, connection_status: "connected")
      broken = create(:waba, connection_status: "connection_lost")

      get "/admin/dashboard", headers: headers
      reports = response.parsed_body["unhealthy_wabas"]

      expect(reports.map { |r| r["waba_id"] }).to eq([ broken.id ])
      expect(reports.map { |r| r["waba_id"] }).not_to include(healthy.id)
      expect(reports.sole["warnings"].first).to match(/Not connected/)
    end

    it "lists the newest workspaces with volume counts" do
      older = create(:workspace, name: "Older Shop", created_at: 2.days.ago)
      create(:workspace, name: "Newer Shop")
      create_list(:contact, 2, workspace: older)
      create(:campaign, workspace: older)

      get "/admin/dashboard", headers: headers
      recent = response.parsed_body["recent_workspaces"]

      expect(recent.map { |w| w["name"] }).to eq([ "Newer Shop", "Older Shop" ])
      expect(recent.last).to include("contacts" => 2, "campaigns" => 1, "suspended" => false)
    end
  end
end
