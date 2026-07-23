module Admin
  # Operator console base. Deliberately NOT ApplicationController: this is the one
  # sanctioned cross-tenant surface — no current_workspace, no tenant scoping.
  # Authenticated by AdminUser tokens only (purpose :admin_api), so tenant user
  # tokens are rejected here and admin tokens are rejected on /v1.
  class BaseController < ActionController::API
    before_action :authenticate_admin!

    attr_reader :current_admin

    rescue_from ActiveRecord::RecordNotFound do
      render json: { error: "Not found" }, status: :not_found
    end

    rescue_from ActiveRecord::RecordInvalid do |e|
      render json: { error: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
    end

    private

    def authenticate_admin!
      token = request.headers["Authorization"].to_s.delete_prefix("Bearer ").presence
      @current_admin = token && AdminUser.from_token(token)
      render json: { error: "Sign in to continue." }, status: :unauthorized unless @current_admin
    end

    # Irreversible actions (workspace destroy) are super_admin-only; staff can
    # look and use reversible switches.
    def require_super_admin!
      return true if current_admin.super_admin?

      render json: { error: "Only a super admin can do that." }, status: :forbidden
      false
    end

    # Every mutating admin action must leave a trail — call this in the same
    # request that performs the change.
    def audit!(action, target: nil, metadata: {})
      AdminAuditLog.record!(admin: current_admin, action:, target:, metadata:, ip: request.remote_ip)
    end
  end
end
