module Meta
  # Facebook's `signed_request`, the payload format for the app-level lifecycle
  # callbacks (Deauthorize, Data Deletion Request). Distinct from the WhatsApp
  # webhook's X-Hub-Signature-256 header (see Whatsapp::Signature) — same app
  # secret, different envelope.
  #
  # Wire format: "<base64url signature>.<base64url payload>", both unpadded.
  # The signature is an HMAC-SHA256 over the ENCODED payload string exactly as
  # received — re-encoding the parsed JSON produces a different string (key
  # order, whitespace) and would never verify.
  #
  # Returns the payload hash, or nil for anything that does not verify. Callers
  # treat nil as "not from Meta" and fail closed: these endpoints are
  # unauthenticated, so the HMAC is the only thing standing between a stranger
  # and a forged account-deletion record.
  module SignedRequest
    ALGORITHM = "HMAC-SHA256".freeze

    def self.parse(signed_request, app_secret)
      return nil if signed_request.blank? || app_secret.blank?

      encoded_sig, encoded_payload = signed_request.to_s.split(".", 2)
      return nil if encoded_sig.blank? || encoded_payload.blank?

      signature = decode(encoded_sig) or return nil
      expected = OpenSSL::HMAC.digest("SHA256", app_secret, encoded_payload)
      return nil unless ActiveSupport::SecurityUtils.secure_compare(expected, signature)

      raw = decode(encoded_payload) or return nil
      payload = JSON.parse(raw)
      return nil unless payload.is_a?(Hash) && payload["algorithm"].to_s.casecmp(ALGORITHM).zero?
      # Every callback identifies a user; without one there is nothing to record
      # against and nothing to delete.
      return nil if payload["user_id"].to_s.blank?

      payload
    rescue JSON::ParserError
      nil
    end

    # Meta strips base64 padding. urlsafe_decode64 tolerates that, but still
    # raises on genuinely malformed input.
    def self.decode(str)
      Base64.urlsafe_decode64(str)
    rescue ArgumentError
      nil
    end
  end
end
