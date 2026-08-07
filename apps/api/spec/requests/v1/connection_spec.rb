require "rails_helper"

RSpec.describe "V1::Connection" do
  let(:user) { create(:user) }
  let(:workspace) { user.workspace }

  describe "GET /v1/connection" do
    it "reports a fresh workspace as needing onboarding" do
      get "/v1/connection", headers: auth_headers(user)

      expect(response.parsed_body).to include(
        "connection_state" => "not_connected",
        "needs_onboarding" => true
      )
    end

    it "stops asking once the owner chose to explore in demo mode" do
      workspace.update!(force_mock: true)

      get "/v1/connection", headers: auth_headers(user)

      expect(response.parsed_body).to include("needs_onboarding" => false)
    end
  end

  describe "POST /v1/connection/simulate" do
    it "connects the workspace without touching Meta, and keeps sending on the mock transport" do
      expect { post "/v1/connection/simulate", headers: auth_headers(user) }
        .to have_enqueued_job(ConnectionSyncJob)

      expect(response.parsed_body).to include("connection_state" => "connected", "needs_onboarding" => false)
      ws = workspace.reload
      expect(ws.token_source).to eq("embedded_signup")
      # A fabricated token must never make the workspace live — every send has
      # to stay on Whatsapp::MockClient or it would 400 against the real API.
      expect(ws.live?).to be(false)
      expect(ws.default_phone_number.meta_phone_number_id).to start_with("mock-")
    end

    # The stored token is fabricated: leaving demo mode would make the workspace
    # live? and point every send at the real Graph API with credentials Meta has
    # never seen. Every campaign would fail, and it would look like Sandesh's fault.
    it "locks the workspace into demo mode afterwards" do
      post "/v1/connection/simulate", headers: auth_headers(user)

      patch "/v1/settings", params: { force_mock: false }.to_json,
                            headers: auth_headers(user).merge("Content-Type" => "application/json")

      expect(response).to have_http_status(:unprocessable_entity)
      expect(workspace.reload.force_mock).to be(true)
      expect(workspace.live?).to be(false)
    end

    it "is refused once the server can run the real flow" do
      allow(Meta::Graph).to receive(:configured?).and_return(true)

      post "/v1/connection/simulate", headers: auth_headers(user)

      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "is owner-only" do
      member = create(:user, workspace:, role: "member")

      post "/v1/connection/simulate", headers: auth_headers(member)

      expect(response).to have_http_status(:forbidden)
    end
  end

  describe "POST /v1/connection/embedded_signup" do
    it "is owner-only" do
      member = create(:user, workspace:, role: "member")

      post "/v1/connection/embedded_signup", params: { code: "x", waba_id: "1" }.to_json,
                                             headers: auth_headers(member).merge("Content-Type" => "application/json")

      expect(response).to have_http_status(:forbidden)
    end

    it "returns the failure and the unchanged connection state" do
      post "/v1/connection/embedded_signup", params: { code: "x", waba_id: "1" }.to_json,
                                             headers: auth_headers(user).merge("Content-Type" => "application/json")

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body).to include("error" => a_string_matching(/isn't configured/),
                                              "connection_state" => "not_connected")
    end
  end

  it "declines to verify an unconfigured workspace" do
    post "/v1/connection/verify", headers: auth_headers(user)
    body = response.parsed_body
    expect(body["ok"]).to be(false)
    expect(body["detail"]).to match(/Not connected/)
  end

  context "with workspace credentials" do
    before { workspace.update!(access_token: "ws-token", phone_number_id: "555001") }

    it "verifies against Graph and persists the verified details" do
      stub_request(:get, "https://graph.facebook.com/v25.0/555001?fields=display_phone_number,verified_name,quality_rating")
        .with(headers: { "Authorization" => "Bearer ws-token" })
        .to_return(status: 200, body: {
          display_phone_number: "+61 480 001 234", verified_name: "Sandesh HQ", quality_rating: "GREEN"
        }.to_json)

      post "/v1/connection/verify", headers: auth_headers(user)

      body = response.parsed_body
      expect(body).to include("ok" => true, "phone" => "+61 480 001 234", "name" => "Sandesh HQ")
      ws = workspace.reload
      expect(ws.business_phone_number).to eq("+61 480 001 234")
      expect(ws.token_verified_at).to be_present
    end

    it "flags an expired token" do
      stub_request(:get, %r{graph\.facebook\.com/v25\.0/555001})
        .to_return(status: 401, body: { error: { message: "Error validating access token: Session has expired" } }.to_json)

      post "/v1/connection/verify", headers: auth_headers(user)

      body = response.parsed_body
      expect(body).to include("ok" => false, "token_expired" => true)
      expect(workspace.reload.token_verified_at).to be_nil
      expect(workspace.connection_state).to eq("connection_lost")
    end

    it "clears the alarm when a reconnected workspace verifies successfully" do
      workspace.connection_lost!("Session has expired")
      stub_request(:get, %r{graph\.facebook\.com/v25\.0/555001})
        .to_return(status: 200, body: { display_phone_number: "+61 480 001 234", quality_rating: "GREEN" }.to_json)

      post "/v1/connection/verify", headers: auth_headers(user)

      expect(workspace.reload.connection_state).to eq("connected")
      expect(workspace.connection_error).to be_nil
    end

    it "reports a network failure without raising" do
      stub_request(:get, %r{graph\.facebook\.com}).to_timeout

      post "/v1/connection/verify", headers: auth_headers(user)
      expect(response.parsed_body["ok"]).to be(false)
      expect(response.parsed_body["detail"]).to match(/Network error/)
    end
  end

  describe "DELETE /v1/connection" do
    let(:workspace) { create(:workspace, :live, waba_id: "9001", phone_number_id: "555001", access_token: "ws-secret") }
    let(:user) { create(:user, workspace:) }

    it "disconnects and returns the connection card the UI redraws from" do
      stub_request(:delete, "https://graph.facebook.com/v25.0/9001/subscribed_apps")
        .to_return(status: 200, body: "{}")

      delete "/v1/connection", headers: auth_headers(user)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("connection_status" => "disconnected",
                                              "has_token" => false,
                                              "meta_unsubscribed" => true)
      expect(workspace.reload.access_token).to be_nil
    end

    # Ending the workspace's connection is not a thing a teammate does.
    it "is owner-only" do
      member = create(:user, workspace:, role: "member")

      delete "/v1/connection", headers: auth_headers(member)

      expect(response).to have_http_status(:forbidden)
      expect(workspace.reload.access_token).to eq("ws-secret")
    end

    it "422s a workspace that has nothing connected" do
      other = create(:user)

      delete "/v1/connection", headers: auth_headers(other)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/isn't connected/)
    end
  end
end
