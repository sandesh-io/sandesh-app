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
      ws.force_mock = ActiveModel::Type::Boolean.new.cast(params[:force_mock]) if params.key?(:force_mock)
      if params.key?(:access_token)
        ws.access_token = params[:access_token].presence
        ws.token_verified_at = nil # a new (or cleared) token is unverified until proven
      end

      ws.save!
      render json: serialize(ws)
    rescue ActiveRecord::RecordNotUnique
      render json: { error: "That phone number ID is already connected to another workspace." }, status: :unprocessable_entity
    end

    private

    def require_owner_for_connection_change!
      return unless CONNECTION_PARAMS.any? { |key| params.key?(key) }

      require_owner!
    end

    def serialize(ws)
      creds = ws.credentials
      {
        mode: ws.live? ? "live" : "mock",
        force_mock: ws.force_mock,
        phone_number_id: creds.phone_number_id.to_s,
        waba_id: creds.waba_id.to_s,
        business_phone_number: ws.business_phone_number.to_s,
        has_token: creds.access_token.present?, # token itself never leaves the server
        connection_source: Whatsapp::Credentials.source_for(ws),
        token_verified_at: ws.token_verified_at,
        quality_rating: ws.quality_rating,
        messaging_tier: ws.live? ? "1K customers/24h (Tier 1)" : "250 customers/24h (unverified)",
        auto_reply_enabled: ws.auto_reply_enabled,
        business_profile: ws.business_profile.to_s,
        auto_reply_rules: ws.auto_reply_rules,
        ai_configured: ENV["ANTHROPIC_API_KEY"].present? || ENV["ANTHROPIC_AUTH_TOKEN"].present?
      }
    end
  end
end
