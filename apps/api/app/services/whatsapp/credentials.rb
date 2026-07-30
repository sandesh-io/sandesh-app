module Whatsapp
  # Resolves WhatsApp Business Platform credentials for a workspace.
  #
  # Resolution order per field: workspace column → environment variable. A single
  # business fills in `.env` and every workspace goes live; a second tenant can be
  # onboarded later by writing its own columns, with no re-architecture.
  #
  # WHATSAPP_ACCESS_TOKEN is the canonical env name; WHATSAPP_TOKEN is still read
  # for back-compat with existing `.env` files.
  Credentials = Data.define(:access_token, :phone_number_id, :waba_id, :app_secret, :graph_version) do
    # A specific line can override the phone_number_id (its meta id); token and
    # WABA stay workspace-level — Meta scopes the access token to the WABA, so
    # every line under a workspace shares them.
    #
    # Only the DEFAULT line may fall back to the workspace column / ENV: a
    # further line with no Meta id must resolve to nothing (configured? false)
    # rather than silently send through the default number.
    def self.for(workspace, phone_number: nil)
      new(
        access_token: first_present(workspace.access_token, ENV["WHATSAPP_ACCESS_TOKEN"], ENV["WHATSAPP_TOKEN"]),
        phone_number_id: resolve_phone_number_id(workspace, phone_number),
        waba_id: first_present(workspace.waba_id, ENV["WHATSAPP_WABA_ID"]),
        app_secret: ENV["WHATSAPP_APP_SECRET"].presence,
        graph_version: ENV.fetch("WHATSAPP_GRAPH_VERSION", "v25.0")
      )
    end

    def self.first_present(*values) = values.find(&:present?)

    def self.resolve_phone_number_id(workspace, phone_number)
      if phone_number && !phone_number.default_line?
        phone_number.meta_phone_number_id.presence
      else
        first_present(phone_number&.meta_phone_number_id, workspace.phone_number_id, ENV["WHATSAPP_PHONE_NUMBER_ID"])
      end
    end

    # The minimum needed to call the Graph messages endpoint.
    def configured? = access_token.present? && phone_number_id.present?

    # Where the token came from, for the settings UI ("configured from environment"
    # reads very differently from "stored on this workspace").
    def self.source_for(workspace)
      return "workspace" if workspace.access_token.present?
      return "environment" if ENV["WHATSAPP_ACCESS_TOKEN"].present? || ENV["WHATSAPP_TOKEN"].present?
      "none"
    end
  end
end
