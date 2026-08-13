module Whatsapp
  # Detaches a phone number from the Cloud API — the inverse of
  # NumberRegistration. After this, Meta will not accept a send on the line and
  # the number is free to be claimed elsewhere (moved to another WABA, or back
  # into the WhatsApp consumer app).
  #
  # It is deliberately NOT a delete. Deregistering says "this line stops
  # sending"; it says nothing about the conversations that ran on it, which are
  # the customer's record of what was said and the evidence behind every consent
  # decision. PhoneNumber#deactivate! is what pairs with this call.
  #
  # Idempotent at Meta in the direction that matters: deregistering a number
  # that is already deregistered is not an error worth surfacing, so a failure
  # here never blocks the local retirement (see V1::PhoneNumbersController#destroy).
  class NumberDeregistration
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
      # Nothing at Meta to detach — a line that was never registered, or a row
      # that never carried an id. Success, because the end state is the one the
      # caller asked for.
      return Result.new(ok: true, error: nil) if meta_id.nil?
      # Same reasoning as NumberRegistration: a simulated connection's token is
      # fabricated, so the real call would fail as a bad token rather than as a
      # demo. Mock and live must leave the row in the same shape.
      #
      # Per LINE for the same reason too, with the failure pointing the other way:
      # asked of the workspace, retiring a REAL second-WABA line reported success
      # without calling Meta, so the number stayed attached to the Cloud API and
      # could not be claimed anywhere else.
      return Result.new(ok: true, error: nil) unless @phone_number.live?

      token = credentials.access_token
      return Result.new(ok: false, error: "No access token for this line.") if token.blank?

      res = Meta::Graph.post("#{meta_id}/deregister", { messaging_product: "whatsapp" }, token:)
      return Result.new(ok: true, error: nil) if res.ok?

      Result.new(ok: false, error: "#{@phone_number.label}: #{res.error}")
    end

    private

    # The number's own WABA holds the token that may detach it.
    def credentials = Credentials.for(@workspace, phone_number: @phone_number)
  end
end
