module Whatsapp
  # Registers a phone number on the Cloud API. A number can exist at Meta, be
  # synced into phone_numbers, show a display number and a quality rating — and
  # still be unable to send a single message until this call succeeds. It is the
  # step people miss when a brand-new connection "works" everywhere except
  # sending.
  #
  # Registration is idempotent at Meta: re-registering a number Sandesh already
  # registered succeeds again.
  class NumberRegistration
    # Meta rejects the PIN when the customer already turned on two-step
    # verification in WhatsApp Manager. Nothing Sandesh can do about it
    # server-side, so it becomes actionable copy rather than a retry.
    PIN_MISMATCH = 133_005

    Result = Data.define(:ok, :error) do
      def ok? = ok
    end

    def self.call(phone_number) = new(phone_number).call

    def initialize(phone_number)
      @phone_number = phone_number
      @workspace = phone_number.workspace
    end

    def call
      meta_id = @phone_number.meta_phone_number_id.presence
      token = @workspace.credentials.access_token
      return Result.new(ok: false, error: "This line has no Meta phone number ID yet.") if meta_id.nil?
      # A simulated connection has no number at Meta to register, and its token
      # is fabricated — calling the real endpoint with it would fail as a bogus
      # token rather than as a demo. Mark the line usable instead, exactly as
      # ConnectionSyncJob#sync_simulated does at connect time, so the mock and
      # the real flow leave the row in the same shape.
      return simulate unless @workspace.live?
      return Result.new(ok: false, error: "No access token for this workspace.") if token.blank?

      res = Meta::Graph.post("#{meta_id}/register",
                             { messaging_product: "whatsapp", pin: @workspace.two_step_pin! },
                             token:)

      if res.ok?
        @phone_number.update!(registered_at: Time.current)
        return Result.new(ok: true, error: nil)
      end

      if res.error_code.to_i == PIN_MISMATCH
        return Result.new(ok: false, error: "#{@phone_number.label}: this number already has a two-step verification PIN " \
                                            "at Meta. Turn two-step verification off in WhatsApp Manager, then sync again.")
      end

      Result.new(ok: false, error: "#{@phone_number.label}: #{res.error}")
    end

    private

    def simulate
      @phone_number.update!(registered_at: Time.current, meta_status: "CONNECTED")
      Result.new(ok: true, error: nil)
    end
  end
end
