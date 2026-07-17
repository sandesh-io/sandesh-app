require "rails_helper"

RSpec.describe MessageTemplate do
  it "rejects marketing templates without an opt-out line" do
    template = build(:message_template, body: "Huge sale, {{1}}! Visit us today.")
    expect(template).not_to be_valid
    expect(template.errors[:body].first).to match(/opt-out/)
  end

  it "allows utility templates without opt-out" do
    template = build(:message_template, category: "UTILITY", body: "Your order {{1}} shipped.")
    expect(template).to be_valid
  end

  it "rejects non-snake-case names" do
    expect(build(:message_template, name: "Bad Name")).not_to be_valid
  end

  describe "#render" do
    it "substitutes variables and falls back to the contact name for blank {{1}}" do
      template = build(:message_template)
      expect(template.render([ "", "25%" ], "Priya")).to eq(
        "Hi Priya! Our sale is on — 25% off. Reply STOP to opt out."
      )
    end
  end
end
