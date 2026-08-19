module Whatsapp
  # Resolves WhatsApp Business Platform credentials for a workspace.
  #
  # Resolution order per field: WABA row → workspace column → environment
  # variable, where the environment step is gated to the ONE workspace `.env`
  # belongs to (see .env_fallback?). Every other tenant resolves its own columns
  # or nothing.
  #
  # WHATSAPP_ACCESS_TOKEN is the canonical env name; WHATSAPP_TOKEN is still read
  # for back-compat with existing `.env` files.
  Credentials = Data.define(:access_token, :phone_number_id, :waba_id, :app_secret, :graph_version) do
    # Meta scopes the access token to the WABA, so the token comes from the
    # WABA the line hangs off — `phone_number.waba`, else the workspace's
    # primary WABA. A specific line can also override the phone_number_id (its
    # meta id).
    #
    # Two fail-closed rules, both about never borrowing another asset's
    # identity:
    #   - Only the DEFAULT line may fall back to the workspace column / ENV for
    #     its phone_number_id: a further line with no Meta id resolves to
    #     nothing (configured? false) rather than silently send through the
    #     default number.
    #   - Only the PRIMARY WABA may fall back to the legacy workspace columns /
    #     ENV for its token: those columns hold the primary WABA's token (that
    #     is where the backfill came from), so a SECOND WABA falling back would
    #     send on the first WABA's account, rating and bill.
    def self.for(workspace, phone_number: nil)
      env = env_fallback?(workspace) ? ENV : {}
      waba = resolve_waba(workspace, phone_number)
      new(
        access_token: resolve_token(workspace, waba, env),
        phone_number_id: resolve_phone_number_id(workspace, phone_number, env),
        waba_id: resolve_waba_id(workspace, waba, env),
        # App-level, not tenant-level, so both stay ungated: the app secret
        # belongs to Sandesh's Meta app, and the Graph version is the same wire
        # format for every tenant. Neither is a credential a customer could own.
        # One secret, for spending — signature VERIFICATION must go through
        # Meta::Graph.app_secrets, which accepts every configured app.
        app_secret: Meta::Graph.app_secret,
        graph_version: ENV.fetch("WHATSAPP_GRAPH_VERSION", "v25.0")
      )
    end

    # `.env` holds ONE business's real Meta token, so it may resolve for one
    # workspace — never for every workspace with empty columns. Ungated, a
    # brand-new signup inherited those credentials, reported live?, and sent
    # through the `.env` owner's number, on their billing, under their quality
    # rating: cross-tenant credential bleed.
    #
    # WHATSAPP_ENV_WORKSPACE_ID names the workspace `.env` belongs to. Unset,
    # the fallback is a development convenience only — production resolves
    # per-workspace columns or nothing, failing closed to mock (an incomplete
    # connection 422s the campaign instead of sending it somewhere unintended).
    def self.env_fallback?(workspace)
      bound = ENV["WHATSAPP_ENV_WORKSPACE_ID"].presence
      return workspace.id.to_s == bound if bound

      !Rails.env.production?
    end

    def self.first_present(*values) = values.find(&:present?)

    # The line's own WABA wins; otherwise the workspace's primary one. A
    # workspace that never connected (or connected before the asset graph
    # existed) has neither, and every field falls through to the legacy columns
    # exactly as before.
    def self.resolve_waba(workspace, phone_number)
      phone_number&.waba || workspace.primary_waba
    end

    def self.resolve_token(workspace, waba, env)
      return waba.access_token.presence if waba && !waba.primary?

      first_present(waba&.access_token, workspace.access_token,
                    env["WHATSAPP_ACCESS_TOKEN"], env["WHATSAPP_TOKEN"])
    end

    def self.resolve_waba_id(workspace, waba, env)
      return waba.waba_id.presence if waba && !waba.primary?

      first_present(waba&.waba_id, workspace.waba_id, env["WHATSAPP_WABA_ID"])
    end

    def self.resolve_phone_number_id(workspace, phone_number, env = ENV)
      if phone_number && !phone_number.default_line?
        phone_number.meta_phone_number_id.presence
      else
        first_present(phone_number&.meta_phone_number_id, workspace.phone_number_id, env["WHATSAPP_PHONE_NUMBER_ID"])
      end
    end

    # The minimum needed to call the Graph messages endpoint.
    def configured? = access_token.present? && phone_number_id.present?

    # Where the token came from, for the settings UI ("configured from environment"
    # reads very differently from "stored on this workspace").
    def self.source_for(workspace)
      # A token on the WABA row is still "stored here", not "from the
      # environment" — that is the distinction Settings is drawing.
      return "workspace" if workspace.access_token.present? || workspace.primary_waba&.access_token.present?
      # Only claim "environment" for the workspace that actually resolves it —
      # otherwise Settings tells an unconnected tenant it is configured.
      return "environment" if env_fallback?(workspace) && (ENV["WHATSAPP_ACCESS_TOKEN"].present? || ENV["WHATSAPP_TOKEN"].present?)
      "none"
    end
  end
end
