require "rails_helper"

# The connection card. Shared by GET /v1/connection, the Embedded Signup
# endpoints and Settings, so anything wrong here is wrong in three places.
RSpec.describe Connections::Serializer do
  let(:workspace) { create(:workspace, :live, waba_id: "WABA-1") }

  it "renders verification and tier from the asset graph, not from guesses" do
    business = create(:meta_business, workspace:, verification_status: "verified")
    create(:waba, workspace:, waba_id: "WABA-1", meta_business: business,
                  messaging_tier: "TIER_10K", max_phone_numbers: 20)

    card = described_class.call(workspace.reload)

    expect(card[:business_verification_status]).to eq("verified")
    expect(card[:business_verification_label]).to eq("Verified")
    expect(card[:business_verification_action_required]).to be(false)
    expect(card[:messaging_tier]).to eq("TIER_10K")
    expect(card[:messaging_tier_label]).to eq("10K customers/24h")
    expect(card[:max_phone_numbers]).to eq(20)
  end

  # The failure the brief names: showing a tier nobody reported trains the
  # customer to plan a campaign around a number that isn't theirs.
  it "reports the tier as unknown rather than defaulting to one" do
    create(:waba, workspace:, waba_id: "WABA-1")

    card = described_class.call(workspace.reload)

    expect(card[:messaging_tier]).to be_nil
    expect(card[:messaging_tier_label]).to be_nil
  end

  it "flags the verification states where Meta is waiting on the customer" do
    business = create(:meta_business, workspace:, verification_status: "pending_need_more_info")
    create(:waba, workspace:, waba_id: "WABA-1", meta_business: business)

    card = described_class.call(workspace.reload)

    expect(card[:business_verification_action_required]).to be(true)
    expect(card[:business_verification_label]).to eq("Meta needs more information")
  end

  it "says so plainly for a workspace with no business row yet" do
    card = described_class.call(workspace)

    expect(card[:business_verification_status]).to eq("unknown")
    expect(card[:business_verification_label]).to eq("Not checked yet")
  end

  # G14: one source of truth. The header and the line table are rendered from
  # the same numbers, so they cannot disagree.
  it "derives the account quality from the lines it lists" do
    workspace.default_phone_number.update!(quality_rating: "GREEN", registered_at: Time.current)
    create(:phone_number, workspace:, quality_rating: "RED", registered_at: Time.current)
    workspace.update!(quality_rating: "GREEN") # the stale column, deliberately disagreeing

    card = described_class.call(workspace.reload)

    expect(card[:quality_rating]).to eq("RED")
    expect(card[:phone_numbers].map { |n| n[:quality_rating] }).to contain_exactly("GREEN", "RED")
  end

  it "never leaks the access token" do
    create(:waba, workspace:, waba_id: "WABA-1", access_token: "EAAG-secret")

    card = described_class.call(workspace.reload)

    expect(card[:has_token]).to be(true)
    expect(card.to_json).not_to include("EAAG-secret")
  end
end
