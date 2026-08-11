require "rails_helper"

RSpec.describe "POST /v1/cable_ticket" do
  let(:workspace) { create(:workspace) }
  let(:user) { create(:user, workspace:) }

  it "mints a ticket the cable connection accepts" do
    post "/v1/cable_ticket", headers: auth_headers(user)

    expect(response).to have_http_status(:ok)
    body = response.parsed_body
    expect(body["expires_in"]).to eq(User::CABLE_TOKEN_TTL.to_i)
    expect(User.from_cable_ticket(body["ticket"])).to eq(user)
  end

  it "requires the bearer token" do
    post "/v1/cable_ticket"

    expect(response).to have_http_status(:unauthorized)
  end

  it "refuses a suspended workspace" do
    workspace.suspend!

    post "/v1/cable_ticket", headers: auth_headers(user)

    expect(response).to have_http_status(:forbidden)
  end

  it "scopes the ticket to the caller, not to whoever asked last" do
    other = create(:user)

    post "/v1/cable_ticket", headers: auth_headers(user)
    ticket = response.parsed_body["ticket"]

    expect(User.from_cable_ticket(ticket)).to eq(user)
    expect(User.from_cable_ticket(ticket)).not_to eq(other)
  end
end
