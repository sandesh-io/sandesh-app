class ApplicationController < ActionController::API
  before_action :authenticate!

  attr_reader :current_user

  # Multi-tenant: every request is scoped to the authenticated user's workspace.
  def current_workspace
    current_user.workspace
  end

  rescue_from ActiveRecord::RecordNotFound do
    render json: { error: "Not found" }, status: :not_found
  end

  rescue_from ActiveRecord::RecordInvalid do |e|
    render json: { error: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
  end

  private

  def authenticate!
    token = request.headers["Authorization"].to_s.delete_prefix("Bearer ").presence
    @current_user = token && User.from_token(token)
    render json: { error: "Sign in to continue." }, status: :unauthorized unless @current_user
  end
end
