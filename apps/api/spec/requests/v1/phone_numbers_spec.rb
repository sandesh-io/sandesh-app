require "rails_helper"

RSpec.describe "V1::PhoneNumbers" do
  let(:owner) { create(:user) }
  let(:workspace) { owner.workspace }
  let(:member) { create(:user, workspace:, role: "member") }

  describe "GET /v1/phone_numbers" do
    it "is open to members and marks the default line" do
      get "/v1/phone_numbers", headers: auth_headers(member)

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["phone_numbers"].sole).to include(
        "id" => workspace.default_phone_number.id,
        "default_line" => true,
        "purpose" => "shared",
        "thread_count" => 0
      )
      # No dedicated campaign line yet → campaigns leave from the default.
      expect(body["campaign_phone_number_id"]).to eq(workspace.default_phone_number.id)
    end

    it "points campaign_phone_number_id at the dedicated campaign line once one exists" do
      line = create(:phone_number, workspace:, purpose: "campaign")

      get "/v1/phone_numbers", headers: auth_headers(member)

      expect(response.parsed_body["campaign_phone_number_id"]).to eq(line.id)
    end
  end

  describe "POST /v1/phone_numbers" do
    it "is owner-only — a member cannot add a line" do
      headers = auth_headers(member) # materialize the workspace (and its default line) first

      expect {
        post "/v1/phone_numbers", params: { meta_phone_number_id: "555002" }, headers:, as: :json
      }.not_to change(PhoneNumber, :count)

      expect(response).to have_http_status(:forbidden)
    end

    it "creates a shared line" do
      expect {
        post "/v1/phone_numbers",
             params: { meta_phone_number_id: "555002", display_phone_number: "+61 400 222 333", display_name: "Support AU" },
             headers: auth_headers(owner), as: :json
      }.to change(workspace.phone_numbers, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(response.parsed_body).to include(
        "meta_phone_number_id" => "555002",
        "purpose" => "shared",
        "label" => "Support AU",
        "default_line" => false
      )
    end

    it "refuses a personal line without an assignee — that would be a black hole" do
      post "/v1/phone_numbers", params: { purpose: "personal" }, headers: auth_headers(owner), as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/required for a personal line/)
    end

    # Regression guard: an unscoped assigned_user_id would hand a line (and every
    # thread on it) to another tenant's member.
    it "404s an assignee from another workspace" do
      headers = auth_headers(owner) # materialize the workspace (and its default line) first
      outsider = create(:user)

      expect {
        post "/v1/phone_numbers", params: { purpose: "personal", assigned_user_id: outsider.id },
             headers:, as: :json
      }.not_to change(PhoneNumber, :count)

      expect(response).to have_http_status(:not_found)
    end

    it "refuses a meta phone number id that is already connected" do
      create(:phone_number, workspace:, meta_phone_number_id: "555002")

      expect {
        post "/v1/phone_numbers", params: { meta_phone_number_id: "555002" },
             headers: auth_headers(owner), as: :json
      }.not_to change(PhoneNumber, :count)

      expect(response).to have_http_status(:unprocessable_entity)
    end

    # "Which line do campaigns leave from" must have exactly one answer — the DB
    # partial unique index is the backstop.
    it "allows only one campaign line per workspace" do
      create(:phone_number, workspace:, purpose: "campaign")

      expect {
        post "/v1/phone_numbers", params: { purpose: "campaign" }, headers: auth_headers(owner), as: :json
      }.not_to change(PhoneNumber, :count)

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe "PATCH /v1/phone_numbers/:id" do
    it "updates purpose and assignment" do
      line = create(:phone_number, workspace:)

      patch "/v1/phone_numbers/#{line.id}",
            params: { purpose: "personal", assigned_user_id: member.id },
            headers: auth_headers(owner), as: :json

      expect(response).to have_http_status(:ok)
      expect(line.reload).to have_attributes(purpose: "personal", assigned_user_id: member.id)
      expect(response.parsed_body["assigned_user"]).to eq("id" => member.id, "name" => member.name)
    end

    it "syncs the workspace connection when the default line's meta id changes" do
      default = workspace.default_phone_number

      patch "/v1/phone_numbers/#{default.id}", params: { meta_phone_number_id: "555777" },
            headers: auth_headers(owner), as: :json

      expect(response).to have_http_status(:ok)
      expect(default.reload.meta_phone_number_id).to eq("555777")
      expect(workspace.reload.phone_number_id).to eq("555777")
    end

    it "refuses turning a second line into the campaign sender" do
      create(:phone_number, workspace:, purpose: "campaign")
      line = create(:phone_number, workspace:)

      patch "/v1/phone_numbers/#{line.id}", params: { purpose: "campaign" },
            headers: auth_headers(owner), as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(line.reload.purpose).to eq("shared")
    end

    it "404s another tenant's line" do
      foreign = create(:phone_number)

      patch "/v1/phone_numbers/#{foreign.id}", params: { display_name: "Mine now" },
            headers: auth_headers(owner), as: :json

      expect(response).to have_http_status(:not_found)
      expect(foreign.reload.display_name).to be_nil
    end
  end

  describe "DELETE /v1/phone_numbers/:id" do
    it "is owner-only" do
      line = create(:phone_number, workspace:)

      delete "/v1/phone_numbers/#{line.id}", headers: auth_headers(member)

      expect(response).to have_http_status(:forbidden)
      expect(line.reload).to be_persisted
    end

    it "refuses the default line — it mirrors the workspace connection" do
      default = workspace.default_phone_number

      delete "/v1/phone_numbers/#{default.id}", headers: auth_headers(owner)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/default line/)
      expect(default.reload).to be_persisted
    end

    # The core of sub-phase B: a Meta-side removal must never take the
    # customer's record of what was said with it.
    it "retires a line that holds conversations and keeps every thread" do
      line = create(:phone_number, workspace:, registered_at: 1.day.ago)
      contact = create(:contact, workspace:)
      convo = workspace.conversations.create!(contact:, phone_number: line)
      message = workspace.messages.create!(contact:, phone_number: line, direction: "outbound", body: "Hi", status: "sent")

      delete "/v1/phone_numbers/#{line.id}", headers: auth_headers(owner)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["deactivated_at"]).to be_present
      expect(line.reload).to be_deactivated
      expect(line).not_to be_sendable
      expect(Conversation.exists?(convo.id)).to be(true)
      expect(Message.exists?(message.id)).to be(true)
    end

    it "retires a registered line even with no traffic on it — it is a real asset at Meta" do
      line = create(:phone_number, workspace:, registered_at: 1.day.ago)

      delete "/v1/phone_numbers/#{line.id}", headers: auth_headers(owner)

      expect(response).to have_http_status(:ok)
      expect(line.reload).to be_deactivated
    end

    # A retired line must not keep the campaign slot — the customer is usually
    # removing it precisely to designate a replacement.
    it "frees the campaign slot when the campaign line is retired" do
      line = create(:phone_number, workspace:, purpose: "campaign", registered_at: 1.day.ago)

      delete "/v1/phone_numbers/#{line.id}", headers: auth_headers(owner)

      expect(response).to have_http_status(:ok)
      expect(line.reload.purpose).to eq("shared")
      expect(workspace.reload.campaign_phone_number).to eq(workspace.default_phone_number)

      post "/v1/phone_numbers", params: { meta_phone_number_id: "555123", purpose: "campaign" },
           headers: auth_headers(owner), as: :json
      expect(response).to have_http_status(:created)
    end

    it "deletes an unregistered line with no history — a typo row leaves nothing behind" do
      line = create(:phone_number, workspace:)

      delete "/v1/phone_numbers/#{line.id}", headers: auth_headers(owner)

      expect(response).to have_http_status(:no_content)
      expect(PhoneNumber.exists?(line.id)).to be(false)
    end
  end

  describe "POST /v1/phone_numbers/:id/request_code" do
    it "is owner-only — a member cannot start verifying a line" do
      line = create(:phone_number, workspace:)

      post "/v1/phone_numbers/#{line.id}/request_code", params: { code_method: "SMS" },
           headers: auth_headers(member), as: :json

      expect(response).to have_http_status(:forbidden)
      expect(line.reload.verification_requested_at).to be_nil
    end

    it "404s another tenant's line" do
      foreign = create(:phone_number)

      post "/v1/phone_numbers/#{foreign.id}/request_code", params: { code_method: "SMS" },
           headers: auth_headers(owner), as: :json

      expect(response).to have_http_status(:not_found)
      expect(foreign.reload.verification_requested_at).to be_nil
    end

    it "records the request and returns the line's verification state" do
      line = create(:phone_number, workspace:)

      post "/v1/phone_numbers/#{line.id}/request_code", params: { code_method: "sms" },
           headers: auth_headers(owner), as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include(
        "id" => line.id,
        "verification_code_method" => "SMS",
        "simulated" => true
      )
      expect(response.parsed_body["verification_requested_at"]).to be_present
    end

    it "422s an unsupported delivery method" do
      line = create(:phone_number, workspace:)

      post "/v1/phone_numbers/#{line.id}/request_code", params: { code_method: "telegram" },
           headers: auth_headers(owner), as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/SMS or voice/)
    end
  end

  describe "POST /v1/phone_numbers/:id/verify_code" do
    let(:line) { create(:phone_number, workspace:) }

    it "is owner-only" do
      line.update!(verification_requested_at: Time.current)

      post "/v1/phone_numbers/#{line.id}/verify_code", params: { code: Whatsapp::NumberVerification::MOCK_CODE },
           headers: auth_headers(member), as: :json

      expect(response).to have_http_status(:forbidden)
      expect(line.reload.registered_at).to be_nil
    end

    it "verifies, registers, and reports both facts separately" do
      line.update!(verification_requested_at: Time.current, verification_code_method: "SMS")

      post "/v1/phone_numbers/#{line.id}/verify_code", params: { code: Whatsapp::NumberVerification::MOCK_CODE },
           headers: auth_headers(owner), as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("code_verification_status" => "VERIFIED", "meta_status" => "CONNECTED")
      expect(response.parsed_body["registered_at"]).to be_present
    end

    # The error path still redraws the card: a failure usually moved something.
    it "422s a wrong code and still returns the line's state" do
      line.update!(verification_requested_at: Time.current)

      post "/v1/phone_numbers/#{line.id}/verify_code", params: { code: "000000" },
           headers: auth_headers(owner), as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body).to include("id" => line.id, "registered_at" => nil)
      expect(response.parsed_body["error"]).to be_present
    end

    it "422s a code for a line nobody requested one for" do
      post "/v1/phone_numbers/#{line.id}/verify_code", params: { code: Whatsapp::NumberVerification::MOCK_CODE },
           headers: auth_headers(owner), as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/Request a verification code/)
    end
  end

  describe "the line's WhatsApp business profile" do
    let(:line) { create(:phone_number, workspace:) }

    it "is owner-only — it carries the business address and contact email" do
      get "/v1/phone_numbers/#{line.id}/profile", headers: auth_headers(member)

      expect(response).to have_http_status(:forbidden)
    end

    it "404s another tenant's line" do
      foreign = create(:phone_number)

      patch "/v1/phone_numbers/#{foreign.id}/profile", params: { about: "Mine now" },
            headers: auth_headers(owner), as: :json

      expect(response).to have_http_status(:not_found)
      expect(foreign.reload.meta_business_profile).to eq({})
    end

    it "round-trips an edit and re-reads identical" do
      patch "/v1/phone_numbers/#{line.id}/profile",
            params: { about: "Fresh beans, daily.", websites: [ "https://brightcoffee.example" ] },
            headers: auth_headers(owner), as: :json

      expect(response).to have_http_status(:ok)
      written = response.parsed_body["profile"]
      expect(written).to include("about" => "Fresh beans, daily.")

      get "/v1/phone_numbers/#{line.id}/profile", headers: auth_headers(owner)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["profile"]).to eq(written)
    end

    # The collision the brief calls out: this is Meta's profile, NOT the free
    # text the owner writes for the AI responder.
    it "leaves the AI responder's business_profile untouched" do
      workspace.update!(business_profile: "We roast our own beans.")

      patch "/v1/phone_numbers/#{line.id}/profile", params: { about: "Fresh beans, daily." },
            headers: auth_headers(owner), as: :json

      expect(workspace.reload.business_profile).to eq("We roast our own beans.")
    end

    it "422s when there is nothing writable in the request" do
      patch "/v1/phone_numbers/#{line.id}/profile", params: { profile_picture_url: "https://x.example/y.png" },
            headers: auth_headers(owner), as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/Nothing to update/)
    end
  end

  describe "POST /v1/phone_numbers/sync" do
    it "422s on a mock workspace — there is no WABA to mirror" do
      post "/v1/phone_numbers/sync", headers: auth_headers(owner)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/Add this workspace's own access token/)
    end
  end
end
