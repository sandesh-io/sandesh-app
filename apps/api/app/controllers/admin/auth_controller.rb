module Admin
  class AuthController < BaseController
    skip_before_action :authenticate_admin!, only: :login

    # Same shape as V1::AuthController's throttle (see the rationale there):
    # per-IP blanket limit plus a per-email counter that only counts failures.
    THROTTLE_STORE = ActiveSupport::Cache::MemoryStore.new(size: 1.megabyte)

    rate_limit to: 20, within: 3.minutes, only: :login, store: THROTTLE_STORE,
               name: "admin_login_ip", with: -> { too_many_attempts }

    EMAIL_FAILURE_LIMIT = 6
    EMAIL_FAILURE_WINDOW = 3.minutes

    # POST /admin/auth/login — no signup counterpart; admins are seeded or minted
    # via `rake admin:create`.
    def login
      email = params[:email].to_s.strip.downcase
      return too_many_attempts if email_failures(email) >= EMAIL_FAILURE_LIMIT

      admin = AdminUser.find_by(email:)
      if admin&.authenticate(params[:password].to_s)
        THROTTLE_STORE.delete(email_failure_key(email))
        render json: session_payload(admin)
      else
        THROTTLE_STORE.increment(email_failure_key(email), 1, expires_in: EMAIL_FAILURE_WINDOW)
        render json: { error: "Wrong email or password." }, status: :unauthorized
      end
    end

    # GET /admin/auth/me
    def me
      render json: session_payload(current_admin, include_token: false)
    end

    private

    def too_many_attempts
      render json: { error: "Too many attempts. Wait a few minutes and try again." },
             status: :too_many_requests
    end

    def email_failure_key(email)
      "admin_auth:login_failures:#{email}"
    end

    def email_failures(email)
      THROTTLE_STORE.read(email_failure_key(email)).to_i
    end

    def session_payload(admin, include_token: true)
      {
        admin: admin.as_json(only: %i[id name email role]),
        token: include_token ? admin.admin_token : nil
      }.compact
    end
  end
end
