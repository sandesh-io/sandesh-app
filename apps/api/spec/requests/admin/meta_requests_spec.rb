require "rails_helper"

RSpec.describe "Admin::MetaRequests" do
  let!(:admin) { create(:admin_user) }
  let(:headers) { admin_auth_headers(admin) }
  let(:workspace) { create(:workspace, name: "Bright Coffee") }

  def deletion(**attrs)
    MetaUserRequest.open_deletion!(meta_user_id: "fb-user-1", payload: { "user_id" => "fb-user-1" }).tap do |r|
      r.update!(attrs) if attrs.any?
    end
  end

  describe "GET /admin/meta_requests" do
    it "requires an admin token" do
      get "/admin/meta_requests"
      expect(response).to have_http_status(:unauthorized)
    end

    it "lists the backlog newest first and counts what still needs a human" do
      old = deletion
      recent = MetaUserRequest.record_deauthorization!(meta_user_id: "fb-user-2", payload: {})
      old.update!(workspace:)

      get "/admin/meta_requests", headers: headers

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["meta_requests"].map { |r| r["id"] }).to eq([ recent.id, old.id ])
      expect(body["meta_requests"].last["workspace"]).to include("name" => "Bright Coffee")
      # Only the unattached one is anybody's job.
      expect(body["pending_unlinked"]).to eq(1)
    end

    it "filters to the requests nobody could match" do
      deletion(workspace: workspace)
      unlinked = MetaUserRequest.record_deauthorization!(meta_user_id: "fb-user-3", payload: {})

      get "/admin/meta_requests", params: { linked: "unlinked" }, headers: headers

      expect(response.parsed_body["meta_requests"].map { |r| r["id"] }).to eq([ unlinked.id ])
    end

    it "finds a request by the confirmation code the customer was given" do
      record = deletion

      get "/admin/meta_requests", params: { q: record.confirmation_code }, headers: headers

      expect(response.parsed_body["meta_requests"].map { |r| r["id"] }).to eq([ record.id ])
    end
  end

  describe "GET /admin/meta_requests/:id" do
    it "includes the raw Meta payload, which is all the operator has to identify them by" do
      record = deletion

      get "/admin/meta_requests/#{record.id}", headers: headers

      expect(response.parsed_body["payload"]).to include("user_id" => "fb-user-1")
    end
  end

  describe "PATCH /admin/meta_requests/:id" do
    # The manual half of the linkage: automatic matching may never work for a
    # callback that names a person rather than a system user, and a deletion
    # request nobody can answer is an App Review problem.
    it "attaches the workspace an operator identified" do
      record = deletion

      patch "/admin/meta_requests/#{record.id}", params: { workspace_id: workspace.id }, headers: headers

      expect(response).to have_http_status(:ok)
      expect(record.reload.workspace).to eq(workspace)
      expect(AdminAuditLog.last).to have_attributes(action: "meta_request.update", target_id: record.id)
    end

    it "closes a request and records when it was answered" do
      record = deletion(workspace: workspace)

      patch "/admin/meta_requests/#{record.id}", params: { status: "completed" }, headers: headers

      expect(record.reload).to have_attributes(status: "completed")
      expect(record.completed_at).to be_present
    end

    it "clears the completion date when a request is reopened" do
      record = deletion(workspace:, status: "completed", completed_at: 1.day.ago)

      patch "/admin/meta_requests/#{record.id}", params: { status: "received" }, headers: headers

      expect(record.reload).to have_attributes(status: "received", completed_at: nil)
    end

    it "refuses a status the model doesn't have" do
      record = deletion

      patch "/admin/meta_requests/#{record.id}", params: { status: "deleted-probably" }, headers: headers

      expect(response).to have_http_status(:unprocessable_entity)
      expect(record.reload.status).to eq("received")
    end

    it "refuses a workspace that doesn't exist rather than dangling the link" do
      record = deletion

      patch "/admin/meta_requests/#{record.id}", params: { workspace_id: 0 }, headers: headers

      expect(response).to have_http_status(:not_found)
      expect(record.reload.workspace).to be_nil
    end
  end
end
