require "rails_helper"

RSpec.describe "V1::Team" do
  let!(:workspace) { create(:workspace) }
  let!(:owner) { create(:user, workspace:, role: "owner") }

  describe "the enabled-owner invariant" do
    it "refuses to demote the last enabled owner even when a disabled owner remains (regression)" do
      create(:user, :disabled, workspace:, role: "owner")

      patch "/v1/team/#{owner.id}", params: { role: "member" }, headers: auth_headers(owner)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/at least one owner/)
      expect(owner.reload.role).to eq("owner")
    end

    it "lets the tenant demote a disabled owner — they don't hold the fort (regression)" do
      disabled_owner = create(:user, :disabled, workspace:, role: "owner")

      patch "/v1/team/#{disabled_owner.id}", params: { role: "member" }, headers: auth_headers(owner)
      expect(response).to have_http_status(:ok)
      expect(disabled_owner.reload.role).to eq("member")
    end

    it "lets the tenant remove a disabled owner (regression)" do
      disabled_owner = create(:user, :disabled, workspace:, role: "owner")

      delete "/v1/team/#{disabled_owner.id}", headers: auth_headers(owner)
      expect(response).to have_http_status(:no_content)
      expect(User.exists?(disabled_owner.id)).to be false
    end

    it "refuses the last enabled owner leaving" do
      create(:user, :disabled, workspace:, role: "owner")

      post "/v1/team/leave", headers: auth_headers(owner)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(User.exists?(owner.id)).to be true
    end
  end
end
