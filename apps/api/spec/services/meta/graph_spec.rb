require "rails_helper"

RSpec.describe Meta::Graph do
  describe "the Graph version a call goes out at" do
    it "uses the app-wide version by default" do
      stub = stub_request(:get, "https://graph.facebook.com/v25.0/me").to_return(status: 200, body: "{}")

      described_class.get("me")

      expect(stub).to have_been_requested
    end

    # /{app-id}/subscriptions returns only the webhook fields that existed in
    # the version you ask at, so the one caller that reads it has to pin a
    # version newer than the send version — otherwise a correctly subscribed
    # v26.0 field reads as missing and the operator goes hunting for a problem
    # that isn't there.
    it "accepts a per-call override" do
      stub = stub_request(:get, "https://graph.facebook.com/v26.0/123/subscriptions").to_return(status: 200, body: "{}")

      described_class.get("123/subscriptions", {}, version: "v26.0")

      expect(stub).to have_been_requested
    end

    it "leaves the app-wide version alone for the next call" do
      stub_request(:get, "https://graph.facebook.com/v26.0/123/subscriptions").to_return(status: 200, body: "{}")
      described_class.get("123/subscriptions", {}, version: "v26.0")
      stub = stub_request(:get, "https://graph.facebook.com/v25.0/me").to_return(status: 200, body: "{}")

      described_class.get("me")

      expect(stub).to have_been_requested
    end
  end
end
