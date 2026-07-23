module Whatsapp
  # Validates Meta's webhook signature: X-Hub-Signature-256 is "sha256=" plus
  # an HMAC-SHA256 of the raw request body keyed by the App Secret. Without this
  # check anyone who finds the webhook URL can forge inbound events — including
  # a forged STOP, which mutates consent records that are legal evidence.
  module Signature
    HEADER = "X-Hub-Signature-256".freeze

    def self.valid?(raw_body, header, app_secret)
      return false if header.blank? || app_secret.blank?

      expected = "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', app_secret, raw_body.to_s)}"
      ActiveSupport::SecurityUtils.secure_compare(expected, header)
    end
  end
end
