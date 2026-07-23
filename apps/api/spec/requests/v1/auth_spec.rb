require "rails_helper"

RSpec.describe "V1::Auth" do
  describe "POST /v1/auth/signup" do
    it "creates workspace + owner and returns a token" do
      post "/v1/auth/signup", params: { name: "Priya", email: "Priya@Example.com", password: "password1234", business_name: "Priya's Store" }

      expect(response).to have_http_status(:created)
      body = response.parsed_body
      expect(body["token"]).to be_present
      expect(body["user"]["email"]).to eq("priya@example.com") # normalized
      expect(body["workspace"]["name"]).to eq("Priya's Store")
      expect(User.find(body["user"]["id"]).role).to eq("owner")
    end
  end

  describe "POST /v1/auth/login" do
    let!(:user) { create(:user, email: "a@b.com", password: "password1234") }

    it "returns a working token for right credentials" do
      post "/v1/auth/login", params: { email: "a@b.com", password: "password1234" }
      expect(response).to have_http_status(:ok)
      token = response.parsed_body["token"]

      get "/v1/summary", headers: { "Authorization" => "Bearer #{token}" }
      expect(response).to have_http_status(:ok)
    end

    it "rejects wrong password" do
      post "/v1/auth/login", params: { email: "a@b.com", password: "nope-nope" }
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "tenancy isolation" do
    it "keeps each workspace's data invisible to the other" do
      mine = create(:user)
      other = create(:user)
      create(:contact, workspace: other.workspace, name: "Their Customer")

      get "/v1/contacts", headers: auth_headers(mine)
      expect(response.parsed_body).to eq([])

      get "/v1/contacts", headers: auth_headers(other)
      expect(response.parsed_body.map { |c| c["name"] }).to eq([ "Their Customer" ])
    end
  end

  it "401s every scoped endpoint without a token" do
    %w[/v1/summary /v1/contacts /v1/campaigns /v1/conversations /v1/message_templates /v1/settings].each do |path|
      get path
      expect(response).to have_http_status(:unauthorized), "#{path} was not protected"
    end
  end
end
