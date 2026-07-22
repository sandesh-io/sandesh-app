require "rails_helper"

RSpec.describe Campaign do
  let(:workspace) { create(:workspace) }
  let(:template) { create(:message_template, workspace:, category: "MARKETING") }

  before do
    MessageRate.find_or_create_by!(category: "MARKETING", market: "AU", effective_from: Date.new(2026, 1, 1)) { |r| r.price_micros = 61_600 }
    MessageRate.find_or_create_by!(category: "MARKETING", market: "GB", effective_from: Date.new(2026, 1, 1)) { |r| r.price_micros = 49_000 }
  end

  describe "#audience" do
    it "matches ANY selected tag and excludes opted-out + excluded tags" do
      keep1 = create(:contact, workspace:, tags: %w[sydney vip])
      keep2 = create(:contact, workspace:, tags: %w[melbourne])
      create(:contact, workspace:, tags: %w[sydney], opt_in_status: "opted_out") # not opted in
      create(:contact, workspace:, tags: %w[sydney cold], opt_in_status: "opted_in")  # excluded
      create(:contact, workspace:, tags: %w[brisbane]) # tag not selected

      campaign = build(:campaign, workspace:, message_template: template,
                                  audience_tags: %w[sydney melbourne], exclude_tags: %w[cold])

      expect(campaign.audience.pluck(:id)).to contain_exactly(keep1.id, keep2.id)
    end

    it "targets all opted-in contacts when no tags are given" do
      a = create(:contact, workspace:)
      b = create(:contact, workspace:)
      campaign = build(:campaign, workspace:, message_template: template, audience_tags: [])
      expect(campaign.audience.pluck(:id)).to contain_exactly(a.id, b.id)
    end
  end

  describe "#estimate_cost_cents" do
    it "prices each recipient by their own market and rounds the total up" do
      create(:contact, workspace:, wa_id: "61400000001", tags: %w[promo]) # AU 61600 micros
      create(:contact, workspace:, wa_id: "44700000001", tags: %w[promo]) # GB 49000 micros
      campaign = build(:campaign, workspace:, message_template: template, audience_tags: %w[promo])

      # (61600 + 49000) micros = 110600 → /10000 = 11.06 → ceil = 12 cents
      expect(campaign.estimate_cost_cents).to eq(12)
    end
  end

  describe ".due" do
    it "returns only scheduled campaigns whose time has passed" do
      past = create(:campaign, workspace:, message_template: template, status: "scheduled", scheduled_at: 1.minute.ago)
      create(:campaign, workspace:, message_template: template, status: "scheduled", scheduled_at: 1.hour.from_now)
      create(:campaign, workspace:, message_template: template, status: "draft")
      expect(Campaign.due.pluck(:id)).to eq([ past.id ])
    end
  end
end
