class InvitationMailer < ApplicationMailer
  # Sent when an owner invites a teammate, and again on resend.
  # Deliberately tolerant: a revoked/accepted/expired invite is a no-op rather than
  # an error, because delivery is async and the invite can change underneath us.
  def invite(invitation)
    @invitation = invitation
    return if @invitation.nil? || !@invitation.active?

    @workspace = invitation.workspace
    @inviter = invitation.invited_by
    @url = "#{web_origin}/join/#{invitation.token}"
    @expires_on = invitation.expires_at.to_date

    subject = if @inviter&.name.present?
      "#{@inviter.name} invited you to #{@workspace.name} on Sandesh"
    else
      "You're invited to #{@workspace.name} on Sandesh"
    end

    mail(to: invitation.email, subject:)
  end
end
