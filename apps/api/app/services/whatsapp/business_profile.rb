module Whatsapp
  # The profile a customer sees when they tap the business name in a WhatsApp
  # chat: about text, address, description, contact email, websites, vertical.
  # Meta scopes it to the PHONE NUMBER, so under Design A — every line its own
  # front door — each line carries its own.
  #
  # Do not confuse with `workspaces.business_profile`, which is free text the
  # owner writes for the AI responder and which Meta never sees. The names
  # collide; the two are unrelated. `Ai::Responder` reads that one, nothing
  # here does.
  #
  # Field list and endpoint verified against Meta's live business-profile
  # reference on 2026-08-07. Values are NOT validated locally: Meta owns the
  # limits and the vertical vocabulary, both of which move, and a stale local
  # copy of either would reject profiles Meta would have accepted. Its own
  # message is surfaced instead.
  module BusinessProfile
    FIELDS = %w[about address description email profile_picture_url websites vertical].freeze
    # profile_picture_url is read-only: setting the picture goes through Meta's
    # resumable-upload flow and a handle, which is a separate integration.
    WRITABLE = %w[about address description email websites vertical].freeze

    Result = Data.define(:ok, :profile, :error) do
      def ok? = ok
    end

    class << self
      # Reads Meta's current profile for the line and mirrors it locally, so the
      # settings card renders from a fact rather than from what we last sent.
      def fetch(phone_number)
        meta_id = phone_number.meta_phone_number_id.presence
        return Result.new(ok: false, profile: {}, error: "This line has no Meta phone number ID yet.") if meta_id.nil?
        # A simulated connection has nothing at Meta to read. Its stored profile
        # is whatever the demo wrote, which is the honest answer here.
        #
        # Asked per LINE (PhoneNumber#live?), because the token is WABA-scoped and
        # so is the profile's front door. Asked of the workspace, a line on a
        # second WABA holding its own token served our stale local copy the moment
        # the primary token went away — the settings card then rendered a profile
        # that was not the one live on that number.
        return Result.new(ok: true, profile: phone_number.meta_business_profile, error: nil) unless phone_number.live?

        token = credentials(phone_number).access_token
        return Result.new(ok: false, profile: {}, error: "No access token for this line.") if token.blank?

        res = Meta::Graph.get("#{meta_id}/whatsapp_business_profile", { fields: FIELDS.join(",") }, token:)
        return Result.new(ok: false, profile: {}, error: res.error) unless res.ok?

        profile = Array(res.body["data"]).first
        return Result.new(ok: false, profile: {}, error: "Unexpected response from WhatsApp.") unless profile.is_a?(Hash)

        store(phone_number, profile)
        Result.new(ok: true, profile:, error: nil)
      end

      # Writes the profile, then RE-READS it. Meta accepts the POST and then
      # normalises — trimming, rejecting a website silently, resolving a
      # vertical — so echoing back what we sent would show the customer a
      # profile that isn't the one live on their number. What we store and
      # return is always what Meta says it holds.
      def update(phone_number, attributes)
        payload = writable(attributes)
        return Result.new(ok: false, profile: {}, error: "Nothing to update.") if payload.empty?

        meta_id = phone_number.meta_phone_number_id.presence
        return Result.new(ok: false, profile: {}, error: "This line has no Meta phone number ID yet.") if meta_id.nil?

        unless phone_number.live?
          # Faithful simulation: the same fields land in the same column, so the
          # settings card and the next fetch behave exactly as they will live.
          merged = phone_number.meta_business_profile.to_h.merge(payload)
          store(phone_number, merged)
          return Result.new(ok: true, profile: merged, error: nil)
        end

        token = credentials(phone_number).access_token
        return Result.new(ok: false, profile: {}, error: "No access token for this line.") if token.blank?

        res = Meta::Graph.post("#{meta_id}/whatsapp_business_profile",
                               payload.merge(messaging_product: "whatsapp"), token:)
        return Result.new(ok: false, profile: {}, error: res.error) unless res.ok?

        fetch(phone_number)
      end

      private

      # Per-line credentials: a second WABA's line sends — and is administered —
      # on its own token, never the primary's.
      def credentials(phone_number) = Credentials.for(phone_number.workspace, phone_number:)

      def store(phone_number, profile)
        phone_number.update!(meta_business_profile: profile)
        # The workspace column mirrors the DEFAULT line only, and only while it
        # is still what ConnectionSyncJob and the settings payload read. Same
        # dual-write posture as the rest of the asset-graph migration.
        phone_number.workspace.update!(meta_business_profile: profile) if phone_number.default_line?
      end

      # Only the fields the caller actually sent, and only the writable ones.
      # Absent keys must stay absent: Meta treats a field it receives as the new
      # value, so passing a nil for something the customer didn't touch would
      # blank it.
      def writable(attributes)
        attributes.to_h.stringify_keys.slice(*WRITABLE).each_with_object({}) do |(key, value), payload|
          payload[key] = key == "websites" ? Array(value).map(&:to_s).reject(&:blank?) : value.to_s
        end
      end
    end
  end
end
