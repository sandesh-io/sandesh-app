module Meta
  # Exchanges the one-time code Embedded Signup hands the browser for a
  # **business integration system user token** (BISU) — the credential scoped to
  # one onboarded customer, which is what lets Sandesh act on their WABA without
  # re-prompting them.
  #
  # Not the same thing as a system user token, which would represent Sandesh's
  # own assets (docs/TECH_PROVIDER.md). Meta publishes no expiry for a BISU and
  # documents no revocation mechanics, so nothing here computes one — expiry is
  # discovered from Cloud API error 190 at send time.
  module TokenExchange
    Result = Data.define(:ok, :access_token, :error) do
      def ok? = ok
    end

    # The code is single-use and short-lived. A retry needs a fresh Embedded
    # Signup run, never a replay of the same code.
    def self.call(code)
      return Result.new(ok: false, access_token: nil, error: "Meta app credentials are not configured.") unless Graph.configured?
      return Result.new(ok: false, access_token: nil, error: "Missing authorization code.") if code.blank?

      res = Graph.get("oauth/access_token", {
        client_id: Graph.app_id,
        client_secret: Graph.app_secret,
        code: code
      })
      return Result.new(ok: false, access_token: nil, error: res.error) unless res.ok?

      token = res.body["access_token"].presence
      return Result.new(ok: false, access_token: nil, error: "Meta returned no access token.") if token.nil?

      Result.new(ok: true, access_token: token, error: nil)
    end
  end
end
