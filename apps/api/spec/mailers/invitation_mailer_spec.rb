require "rails_helper"

RSpec.describe InvitationMailer do
  let(:workspace) { create(:workspace, name: "Acme Retail") }
  let(:inviter) { create(:user, workspace:, name: "Priya Shah") }
  let(:invitation) { create(:invitation, workspace:, invited_by: inviter, email: "new@example.com", role: "member") }

  describe "#invite" do
    it "addresses the invitee and names the inviter and workspace" do
      mail = described_class.invite(invitation)

      expect(mail.to).to eq([ "new@example.com" ])
      expect(mail.subject).to eq("Priya Shah invited you to Acme Retail on Sandesh")
      expect(mail.from).to be_present
    end

    it "links to the web app's join page, not the API host" do
      # Mail is lazy — force rendering inside the block or the env is already restored.
      mail = with_env("WEB_ORIGIN" => "https://app.sandesh.dev") { described_class.invite(invitation).tap(&:message) }

      url = "https://app.sandesh.dev/join/#{invitation.token}"
      expect(mail.html_part.body.to_s).to include(url)
      expect(mail.text_part.body.to_s).to include(url)
    end

    it "falls back to a workspace-only subject when the inviter is gone" do
      orphan = create(:invitation, workspace:, invited_by: nil)

      expect(described_class.invite(orphan).subject).to eq("You're invited to Acme Retail on Sandesh")
    end

    it "sends nothing for a revoked or expired invite — delivery is async, state can move under us" do
      invitation.update!(status: "revoked")
      expect(described_class.invite(invitation).message).to be_a(ActionMailer::Base::NullMail)

      expired = create(:invitation, :expired, workspace:)
      expect(described_class.invite(expired).message).to be_a(ActionMailer::Base::NullMail)
    end
  end
end
