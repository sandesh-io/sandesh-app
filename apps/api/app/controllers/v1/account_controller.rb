module V1
  # PATCH /v1/account — the signed-in user edits their own profile.
  # Password changes require the current password (defence against a hijacked,
  # already-authenticated session silently rotating credentials).
  class AccountController < ApplicationController
    def update
      user = current_user
      user.name = params[:name] if params.key?(:name)
      user.email = params[:email] if params.key?(:email)

      if params[:password].present?
        unless user.authenticate(params[:current_password].to_s)
          return render json: { error: "Current password is incorrect." }, status: :unprocessable_entity
        end
        user.password = params[:password]
      end

      user.save!
      render json: serialize(user)
    end

    private

    def serialize(user)
      user.as_json(only: %i[id name email role])
    end
  end
end
