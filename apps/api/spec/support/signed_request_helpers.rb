# Builds Facebook `signed_request` envelopes the way Meta does: unpadded
# base64url on both halves, HMAC over the ENCODED payload string.
module SignedRequestHelpers
  def signed_request(payload, secret)
    encoded = encode_signed_payload(payload)
    "#{sign_signed_payload(encoded, secret)}.#{encoded}"
  end

  def encode_signed_payload(payload)
    Base64.urlsafe_encode64(payload.to_json, padding: false)
  end

  def sign_signed_payload(encoded_payload, secret)
    Base64.urlsafe_encode64(OpenSSL::HMAC.digest("SHA256", secret, encoded_payload), padding: false)
  end
end

RSpec.configure do |config|
  config.include SignedRequestHelpers
end
