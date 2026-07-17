module V1
  class AuthController < ApplicationController
    skip_before_action :authenticate!, only: %i[signup login]

    # POST /v1/auth/signup — creates a workspace + its owner in one transaction.
    def signup
      user = nil
      ActiveRecord::Base.transaction do
        workspace = Workspace.create!(name: params[:business_name].presence || "#{params[:name]}'s workspace")
        user = workspace.users.create!(
          name: params[:name], email: params[:email],
          password: params[:password], role: "owner"
        )
      end
      render json: session_payload(user), status: :created
    end

    # POST /v1/auth/login
    def login
      user = User.find_by(email: params[:email].to_s.strip.downcase)
      if user&.authenticate(params[:password].to_s)
        render json: session_payload(user)
      else
        render json: { error: "Wrong email or password." }, status: :unauthorized
      end
    end

    # GET /v1/auth/me
    def me
      render json: session_payload(current_user, include_token: false)
    end

    private

    def session_payload(user, include_token: true)
      {
        user: user.as_json(only: %i[id name email role]),
        workspace: user.workspace.as_json(only: %i[id name mode]),
        token: include_token ? user.api_token : nil
      }.compact
    end
  end
end
