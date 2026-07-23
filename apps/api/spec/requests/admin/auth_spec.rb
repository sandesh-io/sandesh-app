require "rails_helper"

RSpec.describe "Admin::Auth" do
  let!(:admin) { create(:admin_user, email: "ops@sandesh.dev", password: "password1234") }

  describe "POST /admin/auth/login" do
    it "returns a working admin token for right credentials" do
      post "/admin/auth/login", params: { email: "ops@sandesh.dev", password: "password1234" }
      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["admin"]["email"]).to eq("ops@sandesh.dev")
      expect(body["admin"]["role"]).to eq("super_admin")

      get "/admin/auth/me", headers: { "Authorization" => "Bearer #{body['token']}" }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["admin"]["email"]).to eq("ops@sandesh.dev")
      expect(response.parsed_body["token"]).to be_nil
    end

    it "rejects wrong password" do
      post "/admin/auth/login", params: { email: "ops@sandesh.dev", password: "nope-nope" }
      expect(response).to have_http_status(:unauthorized)
    end

    it "429s the 7th failed attempt for the same email within the window" do
      6.times { post "/admin/auth/login", params: { email: "ops@sandesh.dev", password: "wrong-guess" } }
      expect(response).to have_http_status(:unauthorized)

      post "/admin/auth/login", params: { email: "ops@sandesh.dev", password: "wrong-guess" }
      expect(response).to have_http_status(:too_many_requests)
    end

    it "keeps blocking even the correct password once the limit is hit" do
      6.times { post "/admin/auth/login", params: { email: "ops@sandesh.dev", password: "wrong-guess" } }

      post "/admin/auth/login", params: { email: "ops@sandesh.dev", password: "password1234" }
      expect(response).to have_http_status(:too_many_requests)
    end

    it "has no signup route" do
      post "/admin/auth/signup", params: { email: "new@sandesh.dev", password: "password1234" }
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "token tier separation" do
    let!(:user) { create(:user) }

    it "rejects an admin token on /v1" do
      get "/v1/summary", headers: admin_auth_headers(admin)
      expect(response).to have_http_status(:unauthorized)
    end

    it "rejects a tenant user token on /admin" do
      get "/admin/workspaces", headers: auth_headers(user)
      expect(response).to have_http_status(:unauthorized)
    end

    it "401s admin endpoints without a token" do
      %w[/admin/auth/me /admin/workspaces].each do |path|
        get path
        expect(response).to have_http_status(:unauthorized), "#{path} was not protected"
      end
    end
  end
end
