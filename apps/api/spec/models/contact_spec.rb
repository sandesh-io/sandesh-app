require "rails_helper"

RSpec.describe Contact do
  it { is_expected.to validate_presence_of(:name) }

  it "rejects wa_id that is not bare E.164 digits" do
    contact = build(:contact, wa_id: "+61412345678")
    expect(contact).not_to be_valid
    expect(contact.errors[:wa_id]).to be_present
  end

  it "enforces wa_id uniqueness per workspace" do
    existing = create(:contact)
    dup = build(:contact, workspace: existing.workspace, wa_id: existing.wa_id)
    expect(dup).not_to be_valid
  end

  describe "#window_open?" do
    it "is true within 24h of the last inbound message" do
      expect(build(:contact, last_inbound_at: 23.hours.ago).window_open?).to be true
    end

    it "is false after 24h or with no inbound at all" do
      expect(build(:contact, last_inbound_at: 25.hours.ago).window_open?).to be false
      expect(build(:contact, last_inbound_at: nil).window_open?).to be false
    end
  end

  describe ".opt_out_message?" do
    it "matches the accepted opt-out keywords despite case, whitespace and punctuation" do
      [ "STOP", "Stop!", " unsubscribe. ", "cancel", "end", "quit",
        "optout", "opt out", "OPT OUT", "opt-out", "unsub", "remove me",
        "Remove me!", "revoke", "stopall" ].each do |body|
        expect(described_class.opt_out_message?(body)).to be(true), "expected #{body.inspect} to opt out"
      end
    end

    it "never opts out on a sentence that merely contains a keyword" do
      [ "stop by the shop tomorrow", "please cancel my order", "please remove me",
        "remove me from your list", "the end is near", "can I quit my plan?", "", nil ].each do |body|
        expect(described_class.opt_out_message?(body)).to be(false), "expected #{body.inspect} NOT to opt out"
      end
    end
  end

  describe "#opt_in! / #opt_out!" do
    it "records consent evidence on opt-in" do
      contact = create(:contact, opt_in_status: "unknown", opted_in_at: nil, opt_in_source: nil)
      contact.opt_in!(source: "keyword_JOIN")
      expect(contact.reload).to have_attributes(opt_in_status: "opted_in", opt_in_source: "keyword_JOIN")
      expect(contact.opted_in_at).to be_present
    end
  end
end
