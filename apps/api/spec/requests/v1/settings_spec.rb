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
    expect(body["auto_reply_rules"]).to eq([{ "keywords" => ["price"], "reply" => "From $49" }])
    expect(user.workspace.reload.business_profile).to eq("We sell shoes.")
  end
end
