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

    # Whatsapp::Credentials reads the primary WABA row before the workspace
    # column. Without the mirror, a customer fixing a dead connection here would
    # keep sending with the credential the WABA row still held.
    describe "mirroring onto the asset graph" do
      let!(:waba) { create(:waba, workspace: user.workspace, waba_id: "777001", access_token: "old-token") }

      it "re-points the primary WABA at the hand-pasted token" do
        patch "/v1/settings",
              params: { phone_number_id: "555010", access_token: "EAAG-fixed" },
              headers: auth_headers(user), as: :json

        expect(waba.reload).to have_attributes(access_token: "EAAG-fixed", token_source: "manual")
        expect(user.workspace.reload.credentials.access_token).to eq("EAAG-fixed")
      end

      it "re-points the primary slot rather than adding a second WABA" do
        patch "/v1/settings", params: { waba_id: "777002" }, headers: auth_headers(user), as: :json

        expect(user.workspace.reload.wabas.count).to eq(1)
        expect(waba.reload.waba_id).to eq("777002")
      end

      it "leaves the WABA's token alone when only demo mode is toggled" do
        patch "/v1/settings", params: { force_mock: true }, headers: auth_headers(user), as: :json

        expect(waba.reload.access_token).to eq("old-token")
      end

      it "refuses to steal a WABA another workspace already holds" do
        create(:waba, workspace: create(:workspace), waba_id: "777099")

        patch "/v1/settings", params: { waba_id: "777099" }, headers: auth_headers(user), as: :json

        expect(response).to have_http_status(:ok)
        expect(waba.reload.waba_id).to eq("777001")
      end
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

    describe "owner gate" do
      let(:member) { create(:user, workspace: user.workspace, role: "member") }

      it "403s a member touching any connection credential" do
        { phone_number_id: "555009", waba_id: "777009",
          access_token: "EAAG-sneaky", force_mock: true }.each do |key, value|
          patch "/v1/settings", params: { key => value }, headers: auth_headers(member), as: :json
          expect(response).to have_http_status(:forbidden), "#{key} was not owner-gated"
        end

        ws = user.workspace.reload
        expect(ws.phone_number_id).to be_nil
        expect(ws.access_token).to be_nil
        expect(ws.force_mock).to be(false)
      end

      it "still lets a member edit the auto-reply configuration" do
        patch "/v1/settings",
              params: { auto_reply_enabled: true, business_profile: "We sell shoes.",
                        auto_reply_rules: [ { keywords: %w[price], reply: "From $49" } ] },
              headers: auth_headers(member), as: :json

        expect(response).to have_http_status(:ok)
        expect(user.workspace.reload).to have_attributes(auto_reply_enabled: true, business_profile: "We sell shoes.")
      end

      it "lets the owner change the connection" do
        patch "/v1/settings", params: { phone_number_id: "555010" }, headers: auth_headers(user), as: :json
        expect(response).to have_http_status(:ok)
        expect(user.workspace.reload.phone_number_id).to eq("555010")
      end
    end

    it "422s when the phone number id is already claimed by another workspace" do
      create(:workspace, phone_number_id: "TAKEN")

      patch "/v1/settings", params: { phone_number_id: "TAKEN" }, headers: auth_headers(user), as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["error"]).to match(/already connected/)
    end
  end
end
