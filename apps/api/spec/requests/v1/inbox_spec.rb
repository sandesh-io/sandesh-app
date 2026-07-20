require "rails_helper"

RSpec.describe "V1 Inbox" do
  let(:user) { create(:user) }
  let(:workspace) { user.workspace }
  let(:contact) { create(:contact, workspace:) }
  let!(:convo) do
    c = workspace.conversations.create!(contact:)
    create(:message, workspace:, contact:, direction: "inbound", body: "Hello")
    c
  end

  describe "GET /v1/conversations" do
    it "returns conversations with filter counts" do
      get "/v1/conversations", headers: auth_headers(user)
      body = response.parsed_body
      expect(body["conversations"].first).to include("name", "status", "unread_count", "window_open")
      expect(body["counts"]).to include("all", "mine", "unassigned", "open", "resolved")
    end

    it "filters to 'mine' by assignment" do
      convo.update!(assigned_user: user)
      get "/v1/conversations", params: { filter: "mine" }, headers: auth_headers(user)
      expect(response.parsed_body["conversations"].length).to eq(1)

      get "/v1/conversations", params: { filter: "unassigned" }, headers: auth_headers(user)
      expect(response.parsed_body["conversations"]).to be_empty
    end
  end

  describe "PATCH assign / status" do
    it "assigns to me and back to unassigned" do
      patch "/v1/conversations/#{convo.id}/assign", params: { user_id: "me" }, headers: auth_headers(user)
      expect(convo.reload.assigned_user_id).to eq(user.id)

      patch "/v1/conversations/#{convo.id}/assign", params: { user_id: nil }, headers: auth_headers(user), as: :json
      expect(convo.reload.assigned_user_id).to be_nil
    end

    it "resolves and snoozes" do
      patch "/v1/conversations/#{convo.id}/status", params: { status: "resolved" }, headers: auth_headers(user)
      expect(convo.reload).to have_attributes(status: "resolved")
      expect(convo.resolved_at).to be_present

      patch "/v1/conversations/#{convo.id}/status", params: { status: "snoozed", snooze_until: 2.hours.from_now.iso8601 }, headers: auth_headers(user)
      expect(convo.reload.status).to eq("snoozed")
    end
  end

  describe "notes" do
    it "adds an internal note with the author" do
      post "/v1/conversations/#{convo.id}/notes", params: { body: "VIP — handle with care" }, headers: auth_headers(user)
      expect(response).to have_http_status(:created)
      expect(response.parsed_body).to include("body" => "VIP — handle with care", "author" => user.name)
    end
  end

  describe "canned replies" do
    it "creates and lists a saved reply, normalizing the shortcut" do
      post "/v1/canned_replies", params: { shortcut: "Order Status", title: "Order status", body: "Checking now!" }, headers: auth_headers(user)
      expect(response.parsed_body["shortcut"]).to eq("order_status")

      get "/v1/canned_replies", headers: auth_headers(user)
      expect(response.parsed_body.map { |r| r["shortcut"] }).to include("order_status")
    end
  end

  describe "AI suggest" do
    it "returns a reason when no AI is configured" do
      post "/v1/conversations/#{convo.id}/suggest", headers: auth_headers(user)
      expect(response.parsed_body).to have_key("suggestion")
    end
  end
end
