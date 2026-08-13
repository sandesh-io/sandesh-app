require "rails_helper"

RSpec.describe Whatsapp::BusinessProfile do
  let(:workspace) do
    create(:workspace, :live, waba_id: "9001", phone_number_id: "555001", access_token: "ws-secret")
  end
  let(:line) { create(:phone_number, workspace:, meta_phone_number_id: "555002") }
  let(:read_endpoint) do
    "https://graph.facebook.com/v25.0/555002/whatsapp_business_profile" \
      "?fields=about,address,description,email,profile_picture_url,websites,vertical"
  end
  let(:write_endpoint) { "https://graph.facebook.com/v25.0/555002/whatsapp_business_profile" }
  let(:live_profile) do
    { "about" => "Fresh beans, daily.", "address" => "12 Smith St", "vertical" => "RETAIL",
      "websites" => [ "https://brightcoffee.example" ] }
  end

  describe ".fetch" do
    it "mirrors Meta's profile onto the line" do
      stub = stub_request(:get, read_endpoint)
        .with(headers: { "Authorization" => "Bearer ws-secret" })
        .to_return(status: 200, body: { data: [ live_profile ] }.to_json)

      result = described_class.fetch(line)

      expect(stub).to have_been_requested.once
      expect(result.ok?).to be(true)
      expect(result.profile).to eq(live_profile)
      expect(line.reload.meta_business_profile).to eq(live_profile)
    end

    it "surfaces Meta's message and writes nothing on failure" do
      stub_request(:get, read_endpoint)
        .to_return(status: 400, body: { error: { message: "Unsupported get request." } }.to_json)

      result = described_class.fetch(line)

      expect(result.ok?).to be(false)
      expect(result.error).to eq("Unsupported get request.")
      expect(line.reload.meta_business_profile).to eq({})
    end

    # A 200 with no data key is not an empty profile — degrading it would blank
    # the customer's live profile in our copy.
    it "refuses a response with no data key" do
      stub_request(:get, read_endpoint).to_return(status: 200, body: { paging: {} }.to_json)

      expect(described_class.fetch(line).ok?).to be(false)
      expect(line.reload.meta_business_profile).to eq({})
    end

    it "mirrors the default line onto the workspace column too, and only the default line" do
      workspace.default_phone_number.update!(meta_phone_number_id: "555002")
      default = workspace.default_phone_number
      stub_request(:get, read_endpoint).to_return(status: 200, body: { data: [ live_profile ] }.to_json)

      described_class.fetch(default)

      expect(workspace.reload.meta_business_profile).to eq(live_profile)
    end
  end

  describe ".update" do
    # Meta accepts the POST and then normalises. Echoing back what we sent would
    # show the customer a profile that isn't the one live on their number.
    it "writes, then re-reads, and stores what Meta says it holds" do
      normalised = live_profile.merge("about" => "Fresh beans, daily.")
      write = stub_request(:post, write_endpoint)
        .with(headers: { "Authorization" => "Bearer ws-secret" },
              body: { about: "  Fresh beans, daily.  ", messaging_product: "whatsapp" }.to_json)
        .to_return(status: 200, body: { success: true }.to_json)
      read = stub_request(:get, read_endpoint).to_return(status: 200, body: { data: [ normalised ] }.to_json)

      result = described_class.update(line, about: "  Fresh beans, daily.  ")

      expect(write).to have_been_requested.once
      expect(read).to have_been_requested.once
      expect(result.ok?).to be(true)
      expect(result.profile).to eq(normalised)
      expect(line.reload.meta_business_profile).to eq(normalised)
    end

    # Meta treats every field it receives as the new value, so sending a key the
    # customer never touched would blank it.
    it "sends only the keys the caller supplied" do
      write = stub_request(:post, write_endpoint)
        .with(body: { email: "hi@brightcoffee.example", messaging_product: "whatsapp" }.to_json)
        .to_return(status: 200, body: {}.to_json)
      stub_request(:get, read_endpoint).to_return(status: 200, body: { data: [ live_profile ] }.to_json)

      described_class.update(line, email: "hi@brightcoffee.example")

      expect(write).to have_been_requested.once
    end

    it "ignores read-only and unknown fields" do
      result = described_class.update(line, profile_picture_url: "https://evil.example/x.png", nickname: "nope")

      expect(result.ok?).to be(false)
      expect(result.error).to eq("Nothing to update.")
    end

    it "normalises websites to a list and drops blanks" do
      write = stub_request(:post, write_endpoint)
        .with(body: { websites: [ "https://a.example" ], messaging_product: "whatsapp" }.to_json)
        .to_return(status: 200, body: {}.to_json)
      stub_request(:get, read_endpoint).to_return(status: 200, body: { data: [ live_profile ] }.to_json)

      described_class.update(line, websites: [ "https://a.example", "" ])

      expect(write).to have_been_requested.once
    end

    it "surfaces Meta's rejection and does not re-read" do
      stub_request(:post, write_endpoint)
        .to_return(status: 400, body: { error: { message: "Invalid vertical." } }.to_json)

      result = described_class.update(line, vertical: "SPACESHIPS")

      expect(result.ok?).to be(false)
      expect(result.error).to eq("Invalid vertical.")
      expect(a_request(:get, read_endpoint)).not_to have_been_made
      expect(line.reload.meta_business_profile).to eq({})
    end
  end

  # A second WABA's line is administered on its own token, never the primary's.
  it "reads a second account's line on that account's token" do
    primary = create(:waba, workspace:, waba_id: "9001", access_token: "primary-token")
    second = create(:waba, workspace:, waba_id: "9002", access_token: "second-token", primary: false)
    line.update!(waba: second)
    stub = stub_request(:get, read_endpoint)
      .with(headers: { "Authorization" => "Bearer second-token" })
      .to_return(status: 200, body: { data: [ live_profile ] }.to_json)

    expect(described_class.fetch(line).ok?).to be(true)
    expect(stub).to have_been_requested.once
    expect(primary).to be_persisted
  end

  # The profile's front door is the NUMBER, and the token that reads it is the
  # WABA's — so the real-or-simulated question is the line's (roadmap 9i). Asked
  # of the workspace, this line served our stale local copy the moment the primary
  # token went away, and the settings card rendered a profile that was not the one
  # live on the customer's number.
  it "reads a second account's line for real when the workspace's own credentials have gone" do
    primary = create(:waba, workspace:, waba_id: "9001", access_token: "primary-token")
    second = create(:waba, workspace:, waba_id: "9002", access_token: "second-token", primary: false)
    line.update!(waba: second, meta_business_profile: { "about" => "a stale local copy" })
    primary.update!(access_token: nil)
    workspace.update!(access_token: nil)
    stub = stub_request(:get, read_endpoint)
      .with(headers: { "Authorization" => "Bearer second-token" })
      .to_return(status: 200, body: { data: [ live_profile ] }.to_json)

    expect(workspace.reload.live?).to be(false) # the workspace answer, still "mock"
    expect(described_class.fetch(line).profile).to eq(live_profile)
    expect(stub).to have_been_requested.once
    expect(line.reload.meta_business_profile).to eq(live_profile)
  end

  describe "a simulated workspace" do
    let(:mock_line) { create(:phone_number, meta_phone_number_id: "mock-phone-1") }

    it "round-trips locally with no network" do
      result = described_class.update(mock_line, about: "Demo shop", websites: [ "https://demo.example" ])

      expect(result.ok?).to be(true)
      expect(mock_line.reload.meta_business_profile)
        .to eq("about" => "Demo shop", "websites" => [ "https://demo.example" ])
      expect(described_class.fetch(mock_line).profile).to eq(mock_line.meta_business_profile)
    end

    it "merges rather than replaces, so an edit to one field keeps the rest" do
      described_class.update(mock_line, about: "Demo shop", address: "1 Test St")
      described_class.update(mock_line, about: "Demo shop v2")

      expect(mock_line.reload.meta_business_profile)
        .to eq("about" => "Demo shop v2", "address" => "1 Test St")
    end
  end
end
