require "rails_helper"

RSpec.describe AdminUser do
  describe "token" do
    let(:admin) { create(:admin_user) }

    it "round-trips through from_token" do
      expect(described_class.from_token(admin.admin_token)).to eq(admin)
    end

    it "rejects garbage" do
      expect(described_class.from_token("not-a-token")).to be_nil
    end

    it "invalidates existing tokens on password change" do
      token = admin.admin_token
      admin.update!(password: "another-password-99")
      expect(described_class.from_token(token)).to be_nil
    end

    it "is not accepted as a tenant user token and vice versa" do
      user = create(:user)
      expect(User.from_token(admin.admin_token)).to be_nil
      expect(described_class.from_token(user.api_token)).to be_nil
    end
  end

  describe "validations" do
    it "normalizes email" do
      admin = create(:admin_user, email: "  OPS@Sandesh.DEV ")
      expect(admin.email).to eq("ops@sandesh.dev")
    end

    it "rejects unknown roles" do
      expect(build(:admin_user, role: "root")).not_to be_valid
    end

    it "rejects short passwords" do
      expect(build(:admin_user, password: "short")).not_to be_valid
    end
  end

  it "super_admin? reflects role" do
    expect(build(:admin_user, role: "super_admin").super_admin?).to be true
    expect(build(:admin_user, role: "staff").super_admin?).to be false
  end
end
