require "rails_helper"

RSpec.describe Ai::Responder do
  let(:workspace) do
    create(:workspace,
           auto_reply_enabled: true,
           business_profile: "We sell shoes. Delivery is free in Sydney.",
           auto_reply_rules: [
             { "keywords" => %w[price cost], "reply" => "Prices start at $49 — full list at example.com/prices" },
             { "keywords" => [ "opening hours" ], "reply" => "We're open 9-6 Mon-Sat." }
           ])
  end
  let(:contact) { create(:contact, workspace:) }

  describe "keyword rules" do
    it "matches case-insensitively anywhere in the message" do
      reply = described_class.new(workspace).call(contact:, inbound_body: "What is the PRICE of these?")
      expect(reply).to include("$49")
    end

    it "matches the first applicable rule" do
      reply = described_class.new(workspace).call(contact:, inbound_body: "opening hours?")
      expect(reply).to eq("We're open 9-6 Mon-Sat.")
    end
  end

  describe "without rules or LLM" do
    it "returns nil so a human follows up" do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("ANTHROPIC_API_KEY").and_return(nil)
      allow(ENV).to receive(:[]).with("ANTHROPIC_AUTH_TOKEN").and_return(nil)

      reply = described_class.new(workspace).call(contact:, inbound_body: "Do you ship to Mars?")
      expect(reply).to be_nil
    end
  end

  describe "#conversation_history (private)" do
    it "starts with a user turn and ends with the inbound message" do
      create(:message, workspace:, contact:, direction: "outbound", body: "Hi there!")
      create(:message, workspace:, contact:, direction: "inbound", body: "Hello")

      history = described_class.new(workspace).send(:conversation_history, contact, "New question")
      expect(history.first[:role]).to eq("user")
      expect(history.last).to eq({ role: "user", content: "New question" })
    end
  end
end
