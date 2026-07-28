require "rails_helper"

RSpec.describe "V1::Invitations" do
  let!(:workspace) { create(:workspace) }
  let!(:owner) { create(:user, workspace:, role: "owner") }

  describe "POST /v1/invitations" do
    it "emails the invite link when the invitation is created" do
      expect {
        post "/v1/invitations", params: { email: "New@Example.com ", role: "member" },
                                headers: auth_headers(owner), as: :json
      }.to have_enqueued_job(ActionMailer::MailDeliveryJob)
        .with("InvitationMailer", "invite", "deliver_now", anything)

      expect(response).to have_http_status(:created)
      invite = workspace.invitations.sole
      expect(invite.email).to eq("new@example.com")
      expect(invite.last_emailed_at).to be_present
      expect(response.parsed_body["last_emailed_at"]).to be_present
    end

    it "still creates the invite when the mailer blows up — the link is shareable by hand" do
      allow(InvitationMailer).to receive(:invite).and_raise(Net::SMTPAuthenticationError.new("bad creds"))

      post "/v1/invitations", params: { email: "new@example.com" }, headers: auth_headers(owner), as: :json

      expect(response).to have_http_status(:created)
      expect(workspace.invitations.pending.count).to eq(1)
      expect(workspace.invitations.sole.last_emailed_at).to be_nil
    end
  end

  describe "POST /v1/invitations/:id/resend" do
    let!(:invite) { create(:invitation, workspace:, invited_by: owner, last_emailed_at: 2.minutes.ago) }

    it "re-sends the same link and stamps last_emailed_at" do
      expect {
        post "/v1/invitations/#{invite.id}/resend", headers: auth_headers(owner)
      }.to have_enqueued_job(ActionMailer::MailDeliveryJob)

      expect(response).to have_http_status(:ok)
      expect(invite.reload.last_emailed_at).to be_within(5.seconds).of(Time.current)
      expect(response.parsed_body["token"]).to eq(invite.token)
    end

    it "refuses inside the cooldown so a click-happy owner can't spam the invitee" do
      invite.update!(last_emailed_at: 5.seconds.ago)

      expect {
        post "/v1/invitations/#{invite.id}/resend", headers: auth_headers(owner)
      }.not_to have_enqueued_job(ActionMailer::MailDeliveryJob)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/try again in a minute/i)
    end

    it "refuses an expired invite and says to send a new one" do
      invite.update!(expires_at: 1.day.ago, last_emailed_at: 8.days.ago)

      post "/v1/invitations/#{invite.id}/resend", headers: auth_headers(owner)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/expired/i)
    end

    it "is owner-only" do
      member = create(:user, workspace:, role: "member")

      post "/v1/invitations/#{invite.id}/resend", headers: auth_headers(member)

      expect(response).to have_http_status(:forbidden)
    end

    it "is scoped to the caller's workspace" do
      other = create(:invitation, workspace: create(:workspace))

      post "/v1/invitations/#{other.id}/resend", headers: auth_headers(owner)

      expect(response).to have_http_status(:not_found)
    end
  end
end
