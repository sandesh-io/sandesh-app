require "rails_helper"

RSpec.describe "Meta app lifecycle callbacks" do
  let(:secret) { "app-secret" }
  let(:payload) { { "algorithm" => "HMAC-SHA256", "user_id" => "1234567890", "issued_at" => 1_750_000_000 } }

  describe "POST /meta/deauthorize" do
    it "records the deauthorization and acknowledges" do
      with_env("WHATSAPP_APP_SECRET" => secret) do
        post "/meta/deauthorize", params: { signed_request: signed_request(payload, secret) }
      end

      expect(response).to have_http_status(:ok)
      record = MetaUserRequest.sole
      expect(record).to have_attributes(kind: "deauthorize", meta_user_id: "1234567890", status: "received")
      expect(record.payload).to include("user_id" => "1234567890")
    end

    # The linkage may or may not be possible depending on which id Meta puts in
    # the callback (docs/TECH_PROVIDER.md, G11) — when it does match, removing
    # the app is a dead token and has to read as one immediately.
    it "disconnects the workspace whose Meta user id it names" do
      workspace = create(:workspace, :live, meta_system_user_id: "1234567890",
                                            connection_status: "connected", token_verified_at: 1.day.ago)

      with_env("WHATSAPP_APP_SECRET" => secret) do
        post "/meta/deauthorize", params: { signed_request: signed_request(payload, secret) }
      end

      expect(response).to have_http_status(:ok)
      expect(MetaUserRequest.sole.workspace).to eq(workspace)
      expect(workspace.reload.connection_status).to eq("connection_lost")
    end

    it "refuses a forged request and records nothing" do
      with_env("WHATSAPP_APP_SECRET" => secret) do
        post "/meta/deauthorize", params: { signed_request: signed_request(payload, "not-the-secret") }
      end

      expect(response).to have_http_status(:bad_request)
      expect(MetaUserRequest.count).to eq(0)
    end

    # These callbacks belong to the app the person installed, which need not be
    # the app the WABA's webhook subscription sits on. Reading one env name only
    # meant whichever half lost the coin toss failed closed on real traffic.
    it "verifies against META_APP_SECRET as well as WHATSAPP_APP_SECRET" do
      with_env("META_APP_SECRET" => secret, "WHATSAPP_APP_SECRET" => "another-app-secret") do
        post "/meta/deauthorize", params: { signed_request: signed_request(payload, secret) }
      end

      expect(response).to have_http_status(:ok)
      expect(MetaUserRequest.sole.meta_user_id).to eq("1234567890")
    end

    it "still refuses a secret configured under neither name" do
      with_env("META_APP_SECRET" => secret, "WHATSAPP_APP_SECRET" => "another-app-secret") do
        post "/meta/deauthorize", params: { signed_request: signed_request(payload, "attacker-secret") }
      end

      expect(response).to have_http_status(:bad_request)
      expect(MetaUserRequest.count).to eq(0)
    end

    # Fails closed with no secret, unlike the WhatsApp webhook: only Meta ever
    # calls this, so an unverifiable request is by definition not from Meta.
    it "refuses everything when no app secret is configured, in every environment" do
      post "/meta/deauthorize", params: { signed_request: signed_request(payload, secret) }

      expect(response).to have_http_status(:bad_request)
      expect(MetaUserRequest.count).to eq(0)
    end
  end

  describe "POST /meta/data-deletion" do
    it "returns Meta's required url + confirmation_code shape and records the request" do
      with_env("WHATSAPP_APP_SECRET" => secret) do
        post "/meta/data-deletion", params: { signed_request: signed_request(payload, secret) }
      end

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      record = MetaUserRequest.sole
      expect(record).to have_attributes(kind: "data_deletion", meta_user_id: "1234567890", status: "received")
      expect(body["confirmation_code"]).to eq(record.confirmation_code)
      expect(body["url"]).to end_with("/meta/data-deletion/#{record.confirmation_code}")
    end

    it "issues an unguessable code per request" do
      codes = 2.times.map do
        with_env("WHATSAPP_APP_SECRET" => secret) do
          post "/meta/data-deletion", params: { signed_request: signed_request(payload, secret) }
        end
        response.parsed_body["confirmation_code"]
      end

      expect(codes.uniq.size).to eq(2)
      expect(codes).to all(match(/\A[0-9a-f]{32}\z/))
    end

    it "refuses a forged request and records nothing" do
      with_env("WHATSAPP_APP_SECRET" => secret) do
        post "/meta/data-deletion", params: { signed_request: signed_request(payload, "not-the-secret") }
      end

      expect(response).to have_http_status(:bad_request)
      expect(MetaUserRequest.count).to eq(0)
    end
  end

  describe "GET /meta/data-deletion/:confirmation_code" do
    it "shows the status of a real request at the url handed to the user" do
      with_env("WHATSAPP_APP_SECRET" => secret) do
        post "/meta/data-deletion", params: { signed_request: signed_request(payload, secret) }
      end
      url = response.parsed_body["url"]

      get url

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("text/html")
      expect(response.body).to include(MetaUserRequest.sole.confirmation_code, "Received")
    end

    it "404s an unknown code" do
      get "/meta/data-deletion/#{SecureRandom.hex(16)}"
      expect(response).to have_http_status(:not_found)
      expect(response.body).to include("No deletion request matches")
    end

    it "escapes the path instead of reflecting it into the page" do
      get "/meta/data-deletion/#{CGI.escape('<script>alert(1)</script>')}"

      expect(response).to have_http_status(:not_found)
      expect(response.body).not_to include("<script>alert(1)</script>")
    end

    it "reports a completed deletion once it has been actioned" do
      record = MetaUserRequest.open_deletion!(meta_user_id: "1", payload: {})
      record.update!(status: "completed", completed_at: Time.current)

      get "/meta/data-deletion/#{record.confirmation_code}"

      expect(response.body).to include("has been deleted")
    end
  end
end
