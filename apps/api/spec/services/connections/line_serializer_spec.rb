require "rails_helper"

# The one line shape. Its whole job is to stop the connection card and the
# numbers list from describing the same line differently, so most of what
# matters here is what it refuses to collapse.
RSpec.describe Connections::LineSerializer do
  let(:workspace) { create(:workspace) }

  it "keeps ownership and sendability as separate facts" do
    line = create(:phone_number, workspace:, code_verification_status: "VERIFIED",
                                 verification_requested_at: 2.minutes.ago, verification_code_method: "SMS",
                                 quality_rating: "GREEN", meta_status: "CONNECTED")

    payload = described_class.call(line)

    # Verified, named, rated — and unable to send a single message, because
    # nothing registered it on the Cloud API. The UI has to be able to say so.
    expect(payload).to include(
      code_verification_status: "VERIFIED",
      verification_code_method: "SMS",
      quality_rating: "GREEN",
      registered: false,
      registered_at: nil
    )
  end

  it "calls a registered line registered" do
    line = create(:phone_number, workspace:, registered_at: Time.current)

    expect(described_class.call(line)).to include(registered: true)
  end

  it "still lists a retired line, with the date it was retired" do
    line = create(:phone_number, workspace:, registered_at: 1.day.ago)
    line.deactivate!

    payload = described_class.call(line)

    expect(payload[:deactivated_at]).to be_present
    expect(payload[:id]).to eq(line.id)
  end

  # Callers listing every line already know which id came first; passing it in
  # is the difference between one query and one per row.
  it "takes the default line from the caller when it knows it" do
    default = workspace.default_phone_number
    other = create(:phone_number, workspace:)

    expect(described_class.call(default, default_line: default.id)).to include(default_line: true)
    expect(described_class.call(other, default_line: default.id)).to include(default_line: false)
  end

  it "works it out itself when the caller doesn't say" do
    expect(described_class.call(workspace.default_phone_number)).to include(default_line: true)
  end

  # The reason this module exists: two endpoints, one line, one description.
  describe "the two surfaces that render it", type: :request do
    it "agrees on every shared key between the connection card and the numbers list" do
      owner = create(:user, workspace:)
      line = workspace.default_phone_number
      line.update!(quality_rating: "YELLOW", meta_status: "PENDING", code_verification_status: "NOT_VERIFIED")

      get "/v1/connection", headers: auth_headers(owner)
      card = response.parsed_body["phone_numbers"].sole

      get "/v1/phone_numbers", headers: auth_headers(owner)
      row = response.parsed_body["phone_numbers"].sole

      expect(row.slice(*card.keys)).to eq(card)
    end
  end
end
