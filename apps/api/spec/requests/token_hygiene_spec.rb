require "rails_helper"

# A WhatsApp access token in a response body is a breach, not a bug: it lets
# the holder send as the customer, read their templates and run up their Meta
# bill. It is also completely silent — nothing fails, the UI looks right, and
# the token sits in a browser cache and a proxy log.
#
# So this sweeps the endpoints that touch connection data with a token nobody
# would type by accident, and fails if the string surfaces anywhere. The point
# is to catch the serializer nobody thought about, which is why it asserts on
# raw response bodies rather than on any particular key.
RSpec.describe "token hygiene" do
  SENTINEL = "EAAG-token-must-never-be-serialized-4f2b".freeze

  let(:workspace) { create(:workspace, access_token: SENTINEL, waba_id: "WABAHYG1", phone_number_id: "PNHYG1") }
  let!(:waba) { create(:waba, workspace:, waba_id: "WABAHYG1", access_token: SENTINEL) }
  let(:owner) { create(:user, workspace:, role: "owner") }
  let(:admin) { create(:admin_user) }

  def expect_clean(path, headers)
    get path, headers: headers
    expect(response).to have_http_status(:ok), "#{path} returned #{response.status}"
    expect(response.body).not_to include(SENTINEL), "#{path} leaked the access token"
  end

  it "never returns the token to the tenant" do
    expect_clean "/v1/connection", auth_headers(owner)
    expect_clean "/v1/settings", auth_headers(owner)
    expect_clean "/v1/workspace", auth_headers(owner)
  end

  # The operator console is cross-tenant by design, which makes it the worst
  # place for a leak: one response would carry every customer's credential.
  it "never returns the token to the operator console" do
    expect_clean "/admin/workspaces", admin_auth_headers(admin)
    expect_clean "/admin/workspaces/#{workspace.id}", admin_auth_headers(admin)
    expect_clean "/admin/dashboard", admin_auth_headers(admin)
  end

  # has_token is the entire contract: the browser learns whether a credential
  # resolves, never what it is.
  it "tells the browser a token exists without telling it the token" do
    get "/v1/connection", headers: auth_headers(owner)

    expect(response.parsed_body["has_token"]).to be(true)
  end

  # Encrypted at rest on both rows. Easy to forget on a new model, and
  # invisible until someone reads a backup.
  it "encrypts the column on every model that stores one" do
    [ Workspace, Waba ].each do |model|
      expect(model.encrypted_attributes).to include(:access_token), "#{model} stores an unencrypted token"
    end
  end

  it "keeps the ciphertext out of the database column" do
    stored = Waba.connection.select_value("SELECT access_token FROM wabas WHERE id = #{waba.id}")

    expect(stored).to be_present
    expect(stored).not_to include(SENTINEL)
  end

  # A token in an exception payload is a token in whatever service receives the
  # report, so the filter has to cover the parameter name the API actually uses.
  it "filters the token out of logs and error reports" do
    filtered = ActiveSupport::ParameterFilter
      .new(Rails.application.config.filter_parameters)
      .filter("access_token" => SENTINEL, "code" => "one-time-code")

    expect(filtered["access_token"]).to eq("[FILTERED]")
  end
end
