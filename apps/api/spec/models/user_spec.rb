require "rails_helper"

RSpec.describe User do
  describe "API tokens" do
    let(:user) { create(:user) }

    it "round-trips — api_token resolves back to the same user" do
      expect(User.from_token(user.api_token)).to eq(user)
    end

    it "returns nil for a garbage token" do
      expect(User.from_token("not-a-token")).to be_nil
      expect(User.from_token(nil)).to be_nil
    end

    # The password salt is signed into the token, so a password change is the
    # stateless revocation switch: every previously issued token dies with it.
    it "invalidates previously issued tokens when the password changes" do
      token = user.api_token
      user.update!(password: "a-new-password-99")
      expect(User.from_token(token)).to be_nil
      expect(User.from_token(user.api_token)).to eq(user) # fresh token still works
    end
  end
end
