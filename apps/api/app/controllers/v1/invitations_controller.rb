module V1
  # Team invitations. Owner-only to create/list/revoke; the preview + accept
  # endpoints are public (the invitee has no account yet — the token is the auth).
  class InvitationsController < ApplicationController
    skip_before_action :authenticate!, only: %i[preview accept]
    before_action :require_owner!, only: %i[index create destroy resend]

    # GET /v1/invitations — pending invites for this workspace
    def index
      invites = current_workspace.invitations.pending.order(created_at: :desc)
      render json: invites.map { |i| serialize(i) }
    end

    # POST /v1/invitations  { email, role }
    def create
      email = params[:email].to_s.strip.downcase
      role = Invitation::ROLES.include?(params[:role]) ? params[:role] : "member"

      if current_workspace.users.exists?(email:)
        return render json: { error: "That email is already on your team." }, status: :unprocessable_entity
      end
      if current_workspace.invitations.pending.exists?(email:)
        return render json: { error: "There's already a pending invite for that email." }, status: :unprocessable_entity
      end

      invite = current_workspace.invitations.create!(email:, role:, invited_by: current_user)
      invite.deliver_email!
      render json: serialize(invite), status: :created
    end

    # POST /v1/invitations/:id/resend — email the same link again
    def resend
      invite = current_workspace.invitations.pending.find(params[:id])
      unless invite.resendable?
        message = invite.expired? ? "This invite has expired — revoke it and send a new one." :
                                    "Just sent that one. Try again in a minute."
        return render json: { error: message }, status: :unprocessable_entity
      end

      invite.deliver_email!
      render json: serialize(invite)
    end

    # DELETE /v1/invitations/:id — revoke a pending invite
    def destroy
      invite = current_workspace.invitations.pending.find(params[:id])
      invite.update!(status: "revoked")
      head :no_content
    end

    # GET /v1/invite/:token — public preview so the accept page can render
    def preview
      invite = Invitation.find_by(token: params[:token])
      unless invite&.active?
        return render json: { valid: false, reason: invite.nil? ? "This invite link is invalid." : invite.status == "accepted" ? "This invite has already been used." : "This invite has expired." }
      end
      render json: {
        valid: true,
        email: invite.email,
        role: invite.role,
        workspace_name: invite.workspace.name,
        invited_by: invite.invited_by&.name
      }
    end

    # POST /v1/invite/:token/accept  { name, password }
    def accept
      invite = Invitation.find_by(token: params[:token])
      return render json: { error: "This invite link is invalid or has expired." }, status: :unprocessable_entity unless invite&.active?
      # Accepting an invite mints a fresh token — same suspension gate as login.
      if invite.workspace.suspended?
        return render json: { error: "This workspace is suspended." }, status: :forbidden
      end
      if User.exists?(email: invite.email)
        return render json: { error: "An account with this email already exists — please sign in instead." }, status: :unprocessable_entity
      end

      user = invite.accept!(name: params[:name], password: params[:password].to_s)
      render json: session_payload(user), status: :created
    end

    private

    def require_owner!
      return if current_user.role == "owner"

      render json: { error: "Only the workspace owner can manage invitations." }, status: :forbidden
    end

    def serialize(invite)
      {
        id: invite.id,
        email: invite.email,
        role: invite.role,
        token: invite.token,
        invited_by: invite.invited_by&.name,
        expires_at: invite.expires_at,
        last_emailed_at: invite.last_emailed_at,
        created_at: invite.created_at
      }
    end

    def session_payload(user)
      {
        user: user.as_json(only: %i[id name email role]),
        workspace: user.workspace.as_json(only: %i[id name mode]),
        token: user.api_token
      }
    end
  end
end
