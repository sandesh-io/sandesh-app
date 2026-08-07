require "rails_helper"

RSpec.describe Connections::Verify do
  let(:workspace) { create(:workspace, :live, phone_number_id: "555001", access_token: "ws-token") }
  let(:endpoint) do
    "https://graph.facebook.com/v25.0/555001?fields=display_phone_number,verified_name,quality_rating"
  end

  it "declines a workspace with nothing to check" do
    result = described_class.call(create(:workspace))

    expect(result.ok?).to be(false)
    expect(result.detail).to eq(described_class::NOT_CONFIGURED)
  end

  it "persists what Meta returned and stamps the check" do
    stub_request(:get, endpoint)
      .with(headers: { "Authorization" => "Bearer ws-token" })
      .to_return(status: 200, body: {
        display_phone_number: "+61 480 001 234", verified_name: "Sandesh HQ", quality_rating: "GREEN"
      }.to_json)

    result = described_class.call(workspace)

    expect(result).to have_attributes(ok: true, phone: "+61 480 001 234", name: "Sandesh HQ")
    expect(workspace.reload.business_phone_number).to eq("+61 480 001 234")
    expect(workspace.token_verified_at).to be_present
  end

  it "ignores a quality rating Meta doesn't model" do
    stub_request(:get, endpoint).to_return(status: 200, body: { quality_rating: "PURPLE" }.to_json)

    # An unrecognised value would fail the model validation and turn a
    # successful check into a 500.
    expect { described_class.call(workspace) }.not_to raise_error
    expect(workspace.reload.quality_rating).to eq("GREEN")
  end

  describe "the shared connection-loss verdict" do
    # The regex this replaced keyed on Meta's message alone, so a coded 190
    # whose text says something else read as a healthy-ish failure and left the
    # workspace "connected" with a dead token.
    it "trusts Meta's error code, not the wording" do
      stub_request(:get, endpoint)
        .to_return(status: 400, body: { error: { message: "Something went wrong", code: 190 } }.to_json)

      result = described_class.call(workspace)

      expect(result).to have_attributes(ok: false, token_expired: true)
      expect(workspace.reload.connection_status).to eq("connection_lost")
    end

    it "still reads an uncoded OAuth message as a loss" do
      stub_request(:get, endpoint)
        .to_return(status: 401, body: { error: { message: "Error validating access token: Session has expired" } }.to_json)

      expect(described_class.call(workspace).token_expired).to be(true)
      expect(workspace.reload.connection_status).to eq("connection_lost")
    end

    it "leaves a working connection alone when Meta merely fails" do
      stub_request(:get, endpoint).to_timeout

      result = described_class.call(workspace)

      expect(result).to have_attributes(ok: false, token_expired: false)
      expect(result.detail).to match(/Network error/)
      expect(workspace.reload.connection_status).not_to eq("connection_lost")
    end

    it "doesn't call a rate limit a connection loss" do
      stub_request(:get, endpoint)
        .to_return(status: 429, body: { error: { message: "Too many calls", code: 4 } }.to_json)

      expect(described_class.call(workspace).token_expired).to be(false)
      expect(workspace.reload.connection_status).not_to eq("connection_lost")
    end
  end

  it "clears the alarm on the WABA row too, not just the workspace" do
    waba = create(:waba, workspace:, waba_id: "9001", connection_status: "connection_lost",
                         connection_error: "Session has expired")
    workspace.update!(connection_status: "connection_lost", connection_error: "Session has expired")
    stub_request(:get, endpoint).to_return(status: 200, body: { display_phone_number: "+61 480 001 234" }.to_json)

    described_class.call(workspace.reload)

    expect(workspace.reload).to have_attributes(connection_status: "connected", connection_error: nil)
    expect(waba.reload).to have_attributes(connection_status: "connected", connection_error: nil)
  end
end
