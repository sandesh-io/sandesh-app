require "rails_helper"

RSpec.describe MessageTemplate do
  it "rejects marketing templates without an opt-out line or Stop button" do
    template = build(:message_template, body: "Huge sale, {{1}}! Visit us today.")
    expect(template).not_to be_valid
    expect(template.errors[:base].join).to match(/opt-out/)
  end

  it "accepts a marketing template whose opt-out is a quick-reply button" do
    template = build(:message_template, body: "Huge sale, {{1}}! Visit us today.",
                                        buttons: [ { "type" => "quick_reply", "text" => "Stop promotions" } ])
    expect(template).to be_valid
  end

  it "allows utility templates without opt-out" do
    template = build(:message_template, category: "UTILITY", body: "Your order {{1}} shipped.")
    expect(template).to be_valid
  end

  it "enforces component character limits" do
    expect(build(:message_template, category: "UTILITY", body: "x" * 1025)).not_to be_valid
    expect(build(:message_template, category: "UTILITY", body: "Hi", footer_text: "y" * 61)).not_to be_valid
    expect(build(:message_template, category: "UTILITY", body: "Hi", header_type: "text", header_text: "z" * 61)).not_to be_valid
  end

  describe "button validation" do
    it "rejects a URL button with no link and a call button with no phone" do
      t = build(:message_template, category: "UTILITY", body: "Hi",
                                   buttons: [ { "type" => "url", "text" => "Go" }, { "type" => "phone", "text" => "Call" } ])
      expect(t).not_to be_valid
      expect(t.errors[:buttons].join).to match(/needs a link/).and match(/needs a phone/)
    end

    it "rejects more than 10 buttons" do
      t = build(:message_template, category: "UTILITY", body: "Hi",
                                   buttons: Array.new(11) { |i| { "type" => "quick_reply", "text" => "B#{i}" } })
      expect(t).not_to be_valid
    end
  end

  describe "platform block" do
    it "refuses a block without a reason (model + DB invariant)" do
      template = create(:message_template)
      expect { template.block!("") }.to raise_error(ActiveRecord::RecordInvalid)
      expect { template.block!(nil) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(template.reload.blocked?).to be false
    end

    it "blocks with a reason and unblocks clean" do
      template = create(:message_template)
      template.block!("Prohibited product")
      expect(template).to have_attributes(blocked?: true, blocked_reason: "Prohibited product")
      template.unblock!
      expect(template.reload).to have_attributes(blocked?: false, blocked_at: nil, blocked_reason: nil)
    end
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
