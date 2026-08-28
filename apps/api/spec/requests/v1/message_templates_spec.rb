require "rails_helper"

RSpec.describe "V1::MessageTemplates" do
  let(:user) { create(:user) }
  let(:workspace) { user.workspace }

  describe "GET /v1/message_templates" do
    it "filters by status, category, and search query" do
      create(:message_template, workspace:, name: "spring_sale", category: "MARKETING", status: "approved")
      create(:message_template, workspace:, name: "order_ping", category: "UTILITY", status: "pending", body: "Order {{1}} shipped.")

      get "/v1/message_templates", params: { status: "approved" }, headers: auth_headers(user)
      expect(response.parsed_body.map { |t| t["name"] }).to eq([ "spring_sale" ])

      get "/v1/message_templates", params: { q: "order" }, headers: auth_headers(user)
      expect(response.parsed_body.map { |t| t["name"] }).to eq([ "order_ping" ])
    end
  end

  describe "POST /v1/message_templates" do
    it "creates a template with header/footer/buttons and queues review" do
      expect {
        post "/v1/message_templates",
             params: {
               name: "welcome_v1", language: "en", category: "MARKETING",
               header_type: "text", header_text: "Welcome!", footer_text: "Reply STOP to opt out",
               body: "Hi {{1}}, welcome aboard!",
               buttons: [ { type: "url", text: "Explore", url: "https://example.com" } ]
             },
             headers: auth_headers(user), as: :json
      }.to have_enqueued_job(MockTemplateReviewJob)

      expect(response).to have_http_status(:created)
      t = workspace.message_templates.sole
      expect(t).to have_attributes(status: "pending", header_type: "text", footer_text: "Reply STOP to opt out")
      expect(t.buttons.first["url"]).to eq("https://example.com")
    end
  end

  describe "review routing" do
    let(:template_params) do
      { name: "live_offer", language: "en", category: "MARKETING", body: "Hi {{1}}! Reply STOP to opt out." }
    end

    it "submits to Meta on a live workspace" do
      workspace.update!(access_token: "tok", phone_number_id: "PN9", waba_id: "WABA9")

      expect {
        post "/v1/message_templates", params: template_params, headers: auth_headers(user), as: :json
      }.to have_enqueued_job(TemplateSubmitJob)
      expect(MockTemplateReviewJob).not_to have_been_enqueued
    end
  end

  describe "POST /v1/message_templates/sync" do
    it "refuses in mock mode — there is nothing to sync" do
      post "/v1/message_templates/sync", headers: auth_headers(user)
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "imports the WABA's templates and returns counts" do
      workspace.update!(access_token: "tok", phone_number_id: "PN9", waba_id: "WABA9")
      stub_request(:get, %r{graph\.facebook\.com/v25\.0/WABA9/message_templates})
        .to_return(status: 200, body: { data: [ {
          "id" => "meta-9", "name" => "imported_offer", "status" => "APPROVED", "category" => "MARKETING",
          "language" => "en", "components" => [ { "type" => "BODY", "text" => "Sale! Reply STOP to opt out." } ]
        } ] }.to_json)

      post "/v1/message_templates/sync", headers: auth_headers(user)

      expect(response.parsed_body).to include("created" => 1, "updated" => 0, "skipped" => [])
      expect(workspace.message_templates.exists?(name: "imported_offer", status: "approved")).to be(true)
    end

    it "returns 502 with the reason when Meta errors" do
      workspace.update!(access_token: "tok", phone_number_id: "PN9", waba_id: "WABA9")
      stub_request(:get, %r{graph\.facebook\.com}).to_return(status: 401, body: { error: { message: "Session has expired" } }.to_json)

      post "/v1/message_templates/sync", headers: auth_headers(user)
      expect(response).to have_http_status(:bad_gateway)
      expect(response.parsed_body["error"]).to eq("Session has expired")
    end
  end

  describe "GET /v1/message_templates/library" do
    it "returns curated starter templates" do
      get "/v1/message_templates/library", headers: auth_headers(user)
      expect(response.parsed_body.length).to be >= 5
      expect(response.parsed_body.first).to include("title", "category", "body", "variables")
    end
  end

  describe "POST /v1/message_templates/:id/duplicate" do
    it "clones as an editable draft with a unique name" do
      src = create(:message_template, workspace:, name: "promo", status: "approved")
      expect {
        post "/v1/message_templates/#{src.id}/duplicate", headers: auth_headers(user)
      }.to change(MessageTemplate, :count).by(1)
      copy = workspace.message_templates.order(:created_at).last
      expect(copy).to have_attributes(name: "promo_copy", status: "draft")
    end
  end

  describe "POST /v1/message_templates/:id/resubmit" do
    it "re-sends a rejected template for review" do
      t = create(:message_template, workspace:, status: "rejected", rejected_reason: "bad format")
      post "/v1/message_templates/#{t.id}/resubmit",
           params: { name: t.name, language: t.language, category: t.category, body: t.body },
           headers: auth_headers(user), as: :json
      expect(response).to have_http_status(:ok)
      expect(t.reload).to have_attributes(status: "pending", rejected_reason: nil)
    end

    it "refuses to resubmit an approved template" do
      t = create(:message_template, workspace:, status: "approved")
      post "/v1/message_templates/#{t.id}/resubmit", params: { body: t.body }, headers: auth_headers(user), as: :json
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "allows a paused template to be repaired — Meta permits unlimited paused edits" do
      t = create(:message_template, workspace:, status: "paused", meta_template_id: "meta-7")
      post "/v1/message_templates/#{t.id}/resubmit", params: { body: "Fixed copy. Reply STOP to opt out." },
           headers: auth_headers(user), as: :json
      expect(response).to have_http_status(:ok)
      expect(t.reload.status).to eq("pending")
    end

    it "refuses a rename once Meta holds the template — the name is fixed up there" do
      t = create(:message_template, workspace:, name: "old_name", status: "rejected", meta_template_id: "meta-7")
      post "/v1/message_templates/#{t.id}/resubmit", params: { name: "new_name", body: t.body },
           headers: auth_headers(user), as: :json
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/fixes a template's name/)
      expect(t.reload.name).to eq("old_name")
    end

    it "still allows a rename on a draft that never reached Meta" do
      t = create(:message_template, workspace:, name: "old_name", status: "draft")
      post "/v1/message_templates/#{t.id}/resubmit", params: { name: "new_name", body: t.body },
           headers: auth_headers(user), as: :json
      expect(response).to have_http_status(:ok)
      expect(t.reload.name).to eq("new_name")
    end

    it "refuses to edit a template the operator has blocked" do
      t = create(:message_template, workspace:, status: "rejected")
      t.block!("policy violation")
      post "/v1/message_templates/#{t.id}/resubmit", params: { body: t.body }, headers: auth_headers(user), as: :json
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/blocked by the platform/)
    end
  end

  describe "DELETE /v1/message_templates/:id" do
    it "deletes a draft locally without calling Meta" do
      t = create(:message_template, workspace:, status: "draft")

      expect {
        delete "/v1/message_templates/#{t.id}", headers: auth_headers(user)
      }.to change(MessageTemplate, :count).by(-1)
      expect(response).to have_http_status(:no_content)
    end

    it "releases the name at Meta before dropping a rejected template" do
      workspace.update!(access_token: "tok", phone_number_id: "PN9", waba_id: "WABA9")
      t = create(:message_template, workspace:, name: "spring_sale", status: "rejected", meta_template_id: "meta-5")
      stub = stub_request(:delete, %r{graph\.facebook\.com/v25\.0/WABA9/message_templates})
        .with(query: { hsm_id: "meta-5", name: "spring_sale" })
        .to_return(status: 200, body: { success: true }.to_json)

      delete "/v1/message_templates/#{t.id}", headers: auth_headers(user)

      expect(response).to have_http_status(:no_content)
      expect(stub).to have_been_requested
      expect(MessageTemplate.exists?(t.id)).to be(false)
    end

    it "keeps the row when Meta refuses — a local-only delete would strand the name" do
      workspace.update!(access_token: "tok", phone_number_id: "PN9", waba_id: "WABA9")
      t = create(:message_template, workspace:, status: "rejected", meta_template_id: "meta-5")
      stub_request(:delete, %r{graph\.facebook\.com}).with(query: hash_including({}))
        .to_return(status: 400, body: { error: { message: "Template is in use" } }.to_json)

      delete "/v1/message_templates/#{t.id}", headers: auth_headers(user)

      expect(response).to have_http_status(:bad_gateway)
      expect(response.parsed_body["error"]).to eq("Template is in use")
      expect(MessageTemplate.exists?(t.id)).to be(true)
    end

    it "refuses an approved template — deleting one locks the name at Meta for 30 days" do
      t = create(:message_template, workspace:, status: "approved")
      delete "/v1/message_templates/#{t.id}", headers: auth_headers(user)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/30 days/)
    end

    it "refuses a template a campaign still points at" do
      t = create(:message_template, workspace:, status: "approved")
      create(:campaign, workspace:, message_template: t)
      t.update_column(:status, "rejected")

      delete "/v1/message_templates/#{t.id}", headers: auth_headers(user)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/campaign/)
      expect(MessageTemplate.exists?(t.id)).to be(true)
    end

    it "refuses a blocked template so the take-down can't be deleted away" do
      t = create(:message_template, workspace:, status: "rejected")
      t.block!("policy violation")
      delete "/v1/message_templates/#{t.id}", headers: auth_headers(user)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(MessageTemplate.exists?(t.id)).to be(true)
    end

    it "is scoped to the caller's workspace" do
      other = create(:message_template, status: "draft")
      expect {
        delete "/v1/message_templates/#{other.id}", headers: auth_headers(user)
      }.not_to change(MessageTemplate, :count)
      expect(response).to have_http_status(:not_found)
    end
  end
end
