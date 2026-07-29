module V1
  class AuthController < ApplicationController
    skip_before_action :authenticate!, only: %i[signup login]

    # Bearer tokens have no lockout of their own, so throttle the two endpoints that
    # mint them. Dedicated store: the app has no shared cache configured in every
    # environment (test uses :null_store) and a throttle that silently no-ops is worse
    # than none. Per-process — with N puma workers the ceiling is N×, still bounded.
    THROTTLE_STORE = ActiveSupport::Cache::MemoryStore.new(size: 2.megabytes)

    # Per-IP: blunt stop on a scripted sweep across many accounts.
    rate_limit to: 20, within: 3.minutes, only: :login, store: THROTTLE_STORE,
               name: "login_ip", with: -> { too_many_attempts }
    rate_limit to: 5, within: 1.hour, only: :signup, store: THROTTLE_STORE,
               name: "signup_ip", with: -> { too_many_attempts }

    # Per-email limit counts FAILURES only (hand-rolled — rate_limit increments on
    # every request, which would let 6 garbage POSTs lock a victim out of their own
    # account, and would 429 a shared team login that's working fine).
    EMAIL_FAILURE_LIMIT = 6
    EMAIL_FAILURE_WINDOW = 3.minutes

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
      email = params[:email].to_s.strip.downcase
      return too_many_attempts if email_failures(email) >= EMAIL_FAILURE_LIMIT

      user = User.find_by(email:)
      if user&.authenticate(params[:password].to_s)
        # Right password, but the operator pulled the plug on this account/tenant.
        if user.disabled?
          return render json: { error: "This account is disabled." }, status: :forbidden
        end
        if user.workspace.suspended?
          return render json: { error: "This workspace is suspended." }, status: :forbidden
        end

        THROTTLE_STORE.delete(email_failure_key(email))
        render json: session_payload(user)
      else
        THROTTLE_STORE.increment(email_failure_key(email), 1, expires_in: EMAIL_FAILURE_WINDOW)
        render json: { error: "Wrong email or password." }, status: :unauthorized
      end
    end

    # GET /v1/auth/me
    def me
      render json: session_payload(current_user, include_token: false)
    end

    private

    def too_many_attempts
      render json: { error: "Too many attempts. Wait a few minutes and try again." },
             status: :too_many_requests
    end

    def email_failure_key(email)
      "auth:login_failures:#{email}"
    end

    def email_failures(email)
      THROTTLE_STORE.read(email_failure_key(email)).to_i
    end

    def session_payload(user, include_token: true)
      {
        user: user.as_json(only: %i[id name email role]),
        # inbox_visibility rides along because it changes what the inbox and
        # dashboard mean ("Unassigned" is not a thing a member can see on a private
        # inbox), and every page already loads this payload.
        workspace: user.workspace.as_json(only: %i[id name mode inbox_visibility]),
        token: include_token ? user.api_token : nil
      }.compact
    end
  end
end
