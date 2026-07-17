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

  describe "#opt_in! / #opt_out!" do
    it "records consent evidence on opt-in" do
      contact = create(:contact, opt_in_status: "unknown", opted_in_at: nil, opt_in_source: nil)
      contact.opt_in!(source: "keyword_JOIN")
      expect(contact.reload).to have_attributes(opt_in_status: "opted_in", opt_in_source: "keyword_JOIN")
      expect(contact.opted_in_at).to be_present
    end
  end
end
