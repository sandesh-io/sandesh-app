module V1
  class SettingsController < ApplicationController
    # Changing these re-points the workspace at a different WhatsApp number (or drops
    # it into demo mode), which decides where every future campaign actually goes.
    # Owner-only — auto-reply copy stays editable by any member.
    CONNECTION_PARAMS = %w[phone_number_id waba_id access_token force_mock].freeze

    before_action :require_owner_for_connection_change!, only: :update

    def show
      render json: serialize(current_workspace)
    end

    # PATCH /v1/settings — auto-reply configuration + WhatsApp connection
    def update
      ws = current_workspace
      ws.auto_reply_enabled = ActiveModel::Type::Boolean.new.cast(params[:auto_reply_enabled]) if params.key?(:auto_reply_enabled)
      ws.business_profile = params[:business_profile] if params.key?(:business_profile)
      if params.key?(:auto_reply_rules)
        ws.auto_reply_rules = Array(params[:auto_reply_rules]).map do |r|
          { "keywords" => Array(r[:keywords]).map(&:to_s).reject(&:blank?), "reply" => r[:reply].to_s }
        end.reject { |r| r["keywords"].empty? || r["reply"].blank? }
      end

      # WhatsApp connection. The token is write-only: accepted here, never serialized back.
      ws.phone_number_id = params[:phone_number_id].presence if params.key?(:phone_number_id)
      ws.waba_id = params[:waba_id].presence if params.key?(:waba_id)
      if params.key?(:force_mock)
        force_mock = ActiveModel::Type::Boolean.new.cast(params[:force_mock])
        # A simulated connection's token is fabricated. Leaving demo mode would
        # make the workspace live? and point every send at the real Graph API
        # with credentials Meta has never seen — every campaign would fail.
        if !force_mock && ws.simulated_connection?
          return render json: {
            error: "This is a demo connection — connect a real WhatsApp Business Account before leaving demo mode."
          }, status: :unprocessable_entity
        end

        ws.force_mock = force_mock
      end
      if params.key?(:access_token)
        ws.access_token = params[:access_token].presence
        ws.token_verified_at = nil # a new (or cleared) token is unverified until proven
        # Pasting a token by hand is the manual path even on a workspace that
        # was connected through Embedded Signup — and clearing it disconnects,
        # so the lifecycle can't be left reading "connected" with no credential.
        ws.token_source = "manual"
        if ws.access_token.present?
          ws.connection_status = "connected"
          ws.connected_at ||= Time.current
          ws.connection_error = nil
        else
          ws.connection_status = "not_connected"
          ws.connected_at = nil
        end
      end

      ws.save!
      mirror_connection_to_primary_waba!(ws)
      render json: serialize(ws)
    rescue ActiveRecord::RecordNotUnique
      render json: { error: "That phone number ID is already connected to another workspace." }, status: :unprocessable_entity
    end

    private

    # Settings edits the legacy workspace columns, but Whatsapp::Credentials
    # reads the primary WABA row FIRST. Without this mirror, a token pasted here
    # would be silently shadowed by the one Embedded Signup left on that row —
    # the customer would fix their connection and keep sending with the dead
    # credential. Dual-write, docs/ASSET_GRAPH.md step 2.
    def mirror_connection_to_primary_waba!(ws)
      # Only the fields this request actually touched. Rewriting the rest from
      # the columns would blank a WABA's real token the moment someone toggled
      # demo mode.
      attributes = {}
      if params.key?(:access_token)
        attributes.merge!(
          access_token: ws.access_token,
          token_source: ws.token_source,
          connection_status: ws.connection_status,
          connected_at: ws.connected_at,
          token_verified_at: ws.token_verified_at
        )
      end
      meta_waba_id = ws.waba_id.presence if params.key?(:waba_id)
      return if attributes.empty? && meta_waba_id.nil?

      # Claimed by another tenant. The legacy column already allows this and
      # fixing that is a separate job; what must not happen is stealing the row.
      return if meta_waba_id && Waba.where(waba_id: meta_waba_id).where.not(workspace_id: ws.id).exists?

      waba = ws.primary_waba
      if waba.nil?
        Waba.record_connection!(workspace: ws, waba_id: meta_waba_id, attributes: attributes) if meta_waba_id
      else
        # Re-pointing the primary slot, not adding a WABA — a hand-edited
        # waba_id is the same connection being corrected. A genuine second WABA
        # arrives through Embedded Signup, never through this form.
        attributes[:waba_id] = meta_waba_id if meta_waba_id
        waba.update!(attributes)
      end
    end

    def require_owner_for_connection_change!
      return unless CONNECTION_PARAMS.any? { |key| params.key?(key) }

      require_owner!
    end

    def serialize(ws)
      creds = ws.credentials
      # The connection half comes from the shared serializer so Settings, the
      # dashboard card and the onboarding gate can never disagree.
      Connections::Serializer.call(ws).merge(
        phone_number_id: creds.phone_number_id.to_s,
        messaging_tier: ws.live? ? "1K customers/24h (Tier 1)" : "250 customers/24h (unverified)",
        auto_reply_enabled: ws.auto_reply_enabled,
        business_profile: ws.business_profile.to_s,
        auto_reply_rules: ws.auto_reply_rules,
        ai_configured: ENV["ANTHROPIC_API_KEY"].present? || ENV["ANTHROPIC_AUTH_TOKEN"].present?
      )
    end
  end
end
