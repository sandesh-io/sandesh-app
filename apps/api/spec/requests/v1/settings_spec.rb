require "rails_helper"

RSpec.describe "V1::Settings" do
  let(:user) { create(:user) }

  it "updates auto-reply configuration and drops malformed rules" do
    patch "/v1/settings",
          params: {
            auto_reply_enabled: true,
            business_profile: "We sell shoes.",
            auto_reply_rules: [
              { keywords: %w[price], reply: "From $49" },
              { keywords: [], reply: "orphan" },       # dropped: no keywords
              { keywords: %w[hours], reply: "" }       # dropped: no reply
            ]
          },
          headers: auth_headers(user), as: :json

    expect(response).to have_http_status(:ok)
    body = response.parsed_body
    expect(body["auto_reply_enabled"]).to be(true)
    expect(body["auto_reply_rules"]).to eq([ { "keywords" => [ "price" ], "reply" => "From $49" } ])
    expect(user.workspace.reload.business_profile).to eq("We sell shoes.")
  end

  describe "WhatsApp connection" do
    it "reports an unconfigured workspace as mock with no token" do
      get "/v1/settings", headers: auth_headers(user)
      body = response.parsed_body
      expect(body).to include("mode" => "mock", "has_token" => false, "connection_source" => "none")
    end

    it "stores credentials and flips the workspace live — the token never comes back" do
      patch "/v1/settings",
            params: { phone_number_id: "555001", waba_id: "777001", access_token: "EAAG-secret" },
            headers: auth_headers(user), as: :json

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body).to include("mode" => "live", "has_token" => true, "connection_source" => "workspace")
      expect(body.to_json).not_to include("EAAG-secret")
      expect(user.workspace.reload.access_token).to eq("EAAG-secret")
    end

    it "reports environment credentials without a stored token" do
      with_env("WHATSAPP_ACCESS_TOKEN" => "env-token", "WHATSAPP_PHONE_NUMBER_ID" => "111") do
        get "/v1/settings", headers: auth_headers(user)
        body = response.parsed_body
        expect(body).to include("mode" => "live", "has_token" => true, "connection_source" => "environment")
        expect(body["phone_number_id"]).to eq("111")
      end
    end

    it "pins a configured workspace to mock via force_mock" do
      user.workspace.update!(access_token: "t", phone_number_id: "555002")

      patch "/v1/settings", params: { force_mock: true }, headers: auth_headers(user), as: :json
      expect(response.parsed_body).to include("mode" => "mock", "force_mock" => true)
    end

    it "clearing the token resets verification state" do
      user.workspace.update!(access_token: "t", phone_number_id: "555003", token_verified_at: Time.current)

      patch "/v1/settings", params: { access_token: "" }, headers: auth_headers(user), as: :json
      ws = user.workspace.reload
      expect(ws.access_token).to be_nil
      expect(ws.token_verified_at).to be_nil
      expect(response.parsed_body).to include("mode" => "mock", "has_token" => false)
    end

    it "422s when the phone number id is already claimed by another workspace" do
      create(:workspace, phone_number_id: "TAKEN")

      patch "/v1/settings", params: { phone_number_id: "TAKEN" }, headers: auth_headers(user), as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["error"]).to match(/already connected/)
    end
  end
end
