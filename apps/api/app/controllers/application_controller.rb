class ApplicationController < ActionController::API
  before_action :authenticate!

  attr_reader :current_user

  # Multi-tenant: every request is scoped to the authenticated user's workspace.
  def current_workspace
    current_user.workspace
  end

  # The single gate for conversation access. On a private inbox a member sees only
  # the threads assigned to them; the owner keeps the full view, because someone
  # has to be able to re-route a mis-assigned thread or cover an absent member.
  # Everything that reaches a conversation — directly, or sideways through a
  # message or contact — resolves through here or Conversation#visible_to?, and a
  # miss is a 404, never a 403: a 403 would confirm the thread exists.
  def visible_conversations
    scope = current_workspace.conversations
    return scope unless current_workspace.private_inbox? && !current_user.owner?

    scope.assigned_to(current_user.id)
  end

  rescue_from ActiveRecord::RecordNotFound do
    render json: { error: "Not found" }, status: :not_found
  end

  rescue_from ActiveRecord::RecordInvalid do |e|
    render json: { error: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
  end

  private

  # Owner-only actions (billing, the WhatsApp connection): a member holds a valid
  # token for this workspace, so authentication alone is not authorization.
  def require_owner!
    return true if current_user.owner?

    render json: { error: "Only the workspace owner can do that." }, status: :forbidden
    false
  end

  def authenticate!
    token = request.headers["Authorization"].to_s.delete_prefix("Bearer ").presence
    @current_user = token && User.from_token(token)
    return render json: { error: "Sign in to continue." }, status: :unauthorized unless @current_user

    # Operator kill switches: tokens are stateless with a 30-day TTL, so
    # suspension and account disabling must be enforced per-request, not just
    # at login.
    if @current_user.disabled?
      render json: { error: "This account is disabled." }, status: :forbidden
    elsif @current_user.workspace.suspended?
      render json: { error: "This workspace is suspended." }, status: :forbidden
    end
  end
end
