require "rails_helper"

RSpec.describe "V1::Connection" do
  let(:user) { create(:user) }
  let(:workspace) { user.workspace }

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
    end

    it "reports a network failure without raising" do
      stub_request(:get, %r{graph\.facebook\.com}).to_timeout

      post "/v1/connection/verify", headers: auth_headers(user)
      expect(response.parsed_body["ok"]).to be(false)
      expect(response.parsed_body["detail"]).to match(/Network error/)
    end
  end
end
