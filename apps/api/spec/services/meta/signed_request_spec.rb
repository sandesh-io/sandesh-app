require "rails_helper"

RSpec.describe Meta::SignedRequest do
  let(:secret) { "app-secret" }
  let(:payload) { { "algorithm" => "HMAC-SHA256", "user_id" => "1234567890", "issued_at" => 1_750_000_000 } }

  it "returns the payload for a correctly signed request" do
    expect(described_class.parse(signed_request(payload, secret), secret)).to include("user_id" => "1234567890")
  end

  it "rejects a payload signed with a different secret" do
    expect(described_class.parse(signed_request(payload, "wrong-secret"), secret)).to be_nil
  end

  # The signature covers the encoded string, so swapping the payload for another
  # validly-encoded one must not verify — otherwise anyone could name any user id.
  it "rejects a request whose payload was swapped after signing" do
    encoded = encode_signed_payload(payload)
    forged = encode_signed_payload(payload.merge("user_id" => "9999999999"))
    expect(described_class.parse("#{sign_signed_payload(encoded, secret)}.#{forged}", secret)).to be_nil
  end

  it "rejects an algorithm other than HMAC-SHA256" do
    downgraded = payload.merge("algorithm" => "none")
    expect(described_class.parse(signed_request(downgraded, secret), secret)).to be_nil
  end

  it "rejects a payload carrying no user id — nothing to record or delete against" do
    expect(described_class.parse(signed_request(payload.except("user_id"), secret), secret)).to be_nil
  end

  it "rejects malformed input instead of raising" do
    [ nil, "", "no-dot-here", "!!!.!!!", ".#{encode_signed_payload(payload)}" ].each do |bad|
      expect(described_class.parse(bad, secret)).to be_nil
    end
  end

  it "rejects everything when no app secret is configured" do
    expect(described_class.parse(signed_request(payload, secret), nil)).to be_nil
  end
end
