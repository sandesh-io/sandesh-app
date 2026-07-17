module V1
  class SettingsController < ApplicationController
    def show
      render json: serialize(current_workspace)
    end

    # PATCH /v1/settings — auto-reply configuration
    def update
      ws = current_workspace
      ws.auto_reply_enabled = ActiveModel::Type::Boolean.new.cast(params[:auto_reply_enabled]) if params.key?(:auto_reply_enabled)
      ws.business_profile = params[:business_profile] if params.key?(:business_profile)
      if params.key?(:auto_reply_rules)
        ws.auto_reply_rules = Array(params[:auto_reply_rules]).map do |r|
          { "keywords" => Array(r[:keywords]).map(&:to_s).reject(&:blank?), "reply" => r[:reply].to_s }
        end.reject { |r| r["keywords"].empty? || r["reply"].blank? }
      end
      ws.save!
      render json: serialize(ws)
    end

    private

    def serialize(ws)
      live = ws.live? && ENV["WHATSAPP_TOKEN"].present?
      {
        mode: live ? "live" : "mock",
        phone_number_id: ws.phone_number_id.to_s,
        waba_id: ws.waba_id.to_s,
        has_token: ENV["WHATSAPP_TOKEN"].present?, # token itself never leaves the server
        quality_rating: ws.quality_rating,
        messaging_tier: live ? "1K customers/24h (Tier 1)" : "250 customers/24h (unverified)",
        auto_reply_enabled: ws.auto_reply_enabled,
        business_profile: ws.business_profile.to_s,
        auto_reply_rules: ws.auto_reply_rules,
        ai_configured: ENV["ANTHROPIC_API_KEY"].present? || ENV["ANTHROPIC_AUTH_TOKEN"].present?
      }
    end
  end
end
