require "rails_helper"

RSpec.describe Whatsapp::PhoneNumberSync do
  let(:workspace) do
    create(:workspace, :live, waba_id: "9001", phone_number_id: "555001", access_token: "ws-secret")
  end
  let(:endpoint) do
    "https://graph.facebook.com/v25.0/9001/phone_numbers" \
      "?fields=id,display_phone_number,verified_name,quality_rating,code_verification_status,status,name_status"
  end

  it "mirrors the WABA's numbers: creates new lines and refreshes existing ones" do
    stub = stub_request(:get, endpoint)
      .with(headers: { "Authorization" => "Bearer ws-secret" })
      .to_return(status: 200, body: {
        data: [
          { id: "555001", display_phone_number: "+61 400 111 111", verified_name: "Sandesh Main", quality_rating: "GREEN",
            code_verification_status: "VERIFIED", status: "CONNECTED", name_status: "APPROVED" },
          { id: "555002", display_phone_number: "+61 400 222 222", verified_name: "Sandesh Support", quality_rating: "GREEN",
            code_verification_status: "VERIFIED", status: "PENDING", name_status: "PENDING_REVIEW" }
        ]
      }.to_json)

    result = described_class.call(workspace)

    expect(stub).to have_been_requested.once
    expect(result.ok?).to be(true)
    expect(result.synced).to eq(2)
    expect(result.skipped).to be_empty

    default = workspace.default_phone_number.reload
    expect(default.display_phone_number).to eq("+61 400 111 111")
    expect(default.display_name).to eq("Sandesh Main")

    # Purpose and assignment are local decisions — a fresh line lands shared and unowned.
    added = workspace.phone_numbers.find_by(meta_phone_number_id: "555002")
    expect(added).to have_attributes(
      display_phone_number: "+61 400 222 222",
      display_name: "Sandesh Support",
      purpose: "shared",
      assigned_user_id: nil,
      # Meta's own per-line facts ride along: a line can be synced and still
      # not be CONNECTED, which is the difference between visible and usable.
      meta_status: "PENDING",
      code_verification_status: "VERIFIED",
      name_status: "PENDING_REVIEW"
    )
  end

  it "never steals a line already connected to another workspace — reports it as skipped" do
    other = create(:workspace)
    foreign_line = create(:phone_number, workspace: other, meta_phone_number_id: "555009")

    stub_request(:get, endpoint).to_return(status: 200, body: {
      data: [
        { id: "555009", display_phone_number: "+61 400 999 999" },
        { id: "555002", display_phone_number: "+61 400 222 222" }
      ]
    }.to_json)

    result = described_class.call(workspace)

    expect(result.ok?).to be(true)
    expect(result.synced).to eq(1)
    expect(result.skipped.sole).to include("+61 400 999 999")
    expect(foreign_line.reload.workspace_id).to eq(other.id)
    expect(workspace.phone_numbers.where(meta_phone_number_id: "555009")).to be_empty
  end

  it "surfaces Meta's error message on a Graph error" do
    stub_request(:get, endpoint)
      .to_return(status: 400, body: { error: { message: "Unsupported get request." } }.to_json)

    result = described_class.call(workspace)

    expect(result.ok?).to be(false)
    expect(result.error).to eq("Unsupported get request.")
    expect(workspace.phone_numbers.count).to eq(1) # nothing mirrored on failure
  end

  it "refuses to run without a live connection and a WABA id" do
    result = described_class.call(create(:workspace))

    expect(result.ok?).to be(false)
    expect(result.error).to match(/Add this workspace's own access token/)
    # WebMock's disable_net_connect! proves no request was even attempted.
  end

  # Meta scopes both the number list and the token to the WABA. Syncing only the
  # primary leaves the second account's lines invisible; syncing it on the
  # primary's token lists the wrong account's numbers.
  describe "a workspace holding two WABAs" do
    let(:primary) { create(:waba, workspace:, waba_id: "9001", access_token: "primary-token") }
    let(:second) { create(:waba, workspace:, waba_id: "9002", access_token: "second-token", primary: false) }

    def endpoint_for(waba_id)
      "https://graph.facebook.com/v25.0/#{waba_id}/phone_numbers" \
        "?fields=id,display_phone_number,verified_name,quality_rating,code_verification_status,status,name_status"
    end

    it "reads each account on its own token and hangs each line off the account it came from" do
      primary
      second
      first_call = stub_request(:get, endpoint_for("9001"))
        .with(headers: { "Authorization" => "Bearer primary-token" })
        .to_return(status: 200, body: { data: [ { id: "555001", display_phone_number: "+61 400 111 111" } ] }.to_json)
      second_call = stub_request(:get, endpoint_for("9002"))
        .with(headers: { "Authorization" => "Bearer second-token" })
        .to_return(status: 200, body: { data: [ { id: "777001", display_phone_number: "+44 7700 900 111" } ] }.to_json)

      result = described_class.call(workspace)

      expect(first_call).to have_been_requested.once
      expect(second_call).to have_been_requested.once
      expect(result.ok?).to be(true)
      expect(result.synced).to eq(2)

      # The waba_id default in PhoneNumber only ever points at the PRIMARY, so
      # an unpinned second-account line would resolve the wrong token on send.
      expect(workspace.phone_numbers.find_by(meta_phone_number_id: "777001").waba).to eq(second)
      expect(workspace.phone_numbers.find_by(meta_phone_number_id: "555001").waba).to eq(primary)
    end

    it "keeps the numbers that synced when one account's token is dead" do
      primary
      second
      stub_request(:get, endpoint_for("9001"))
        .to_return(status: 200, body: { data: [ { id: "555001", display_phone_number: "+61 400 111 111" } ] }.to_json)
      stub_request(:get, endpoint_for("9002"))
        .to_return(status: 400, body: { error: { message: "Session expired." } }.to_json)

      result = described_class.call(workspace)

      expect(result.ok?).to be(true)
      expect(result.synced).to eq(1)
      expect(result.skipped.join).to include("9002", "Session expired.")
    end

    it "fails outright only when every account fails" do
      primary
      second
      stub_request(:get, endpoint_for("9001")).to_return(status: 400, body: { error: { message: "Nope." } }.to_json)
      stub_request(:get, endpoint_for("9002")).to_return(status: 400, body: { error: { message: "Also nope." } }.to_json)

      result = described_class.call(workspace)

      expect(result.ok?).to be(false)
      expect(result.error).to include("9001", "9002")
    end

    # An account we can't read is not an account with no numbers — saying
    # nothing about it would read as "synced, nothing there".
    it "reports a WABA with no token instead of skipping it silently" do
      primary
      create(:waba, workspace:, waba_id: "9003", access_token: nil, primary: false)
      stub_request(:get, endpoint_for("9001")).to_return(status: 200, body: { data: [] }.to_json)

      result = described_class.call(workspace)

      expect(result.ok?).to be(true)
      expect(result.skipped.join).to include("9003", "no access token")
    end

    # The same fail-closed cut-off Whatsapp::Credentials enforces: those legacy
    # columns hold the PRIMARY's token, so a second WABA borrowing them would
    # list the first account's numbers and then claim them as its own lines.
    it "never lets a second WABA fall back to the legacy workspace columns" do
      primary
      create(:waba, workspace:, waba_id: "9004", access_token: nil, primary: false)
      stub_request(:get, endpoint_for("9001")).to_return(status: 200, body: { data: [] }.to_json)

      described_class.call(workspace)

      expect(a_request(:get, endpoint_for("9004"))).not_to have_been_made
      expect(WebMock).not_to have_requested(:get, endpoint_for("9001")).with(headers: { "Authorization" => "Bearer ws-secret" })
    end
  end
end
