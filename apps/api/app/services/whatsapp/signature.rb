module Whatsapp
  # Validates Meta's webhook signature: X-Hub-Signature-256 is "sha256=" plus
  # an HMAC-SHA256 of the raw request body keyed by the App Secret. Without this
  # check anyone who finds the webhook URL can forge inbound events — including
  # a forged STOP, which mutates consent records that are legal evidence.
  module Signature
    HEADER = "X-Hub-Signature-256".freeze

    # `app_secret` may be one secret or several (see Meta::Graph.app_secrets).
    # Several is not a weakening: every candidate is one of Sandesh's own app
    # secrets, and the header still has to be an exact HMAC of this exact body
    # under one of them. It exists because the WABA webhook subscription and
    # Embedded Signup can sit on different Meta apps mid-migration, and the
    # subscription's app is the one that signs — accepting only the other app's
    # secret 403s every event Meta sends.
    def self.valid?(raw_body, header, app_secret)
      return false if header.blank?

      secrets = Array(app_secret).select(&:present?)
      return false if secrets.empty?

      secrets.any? do |secret|
        expected = "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', secret, raw_body.to_s)}"
        ActiveSupport::SecurityUtils.secure_compare(expected, header)
      end
    end
  end
end
