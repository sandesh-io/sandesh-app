require "rails_helper"

RSpec.describe Whatsapp::NumberVerification do
  let(:workspace) do
    create(:workspace, :live, waba_id: "9001", phone_number_id: "555001", access_token: "ws-secret")
  end
  let(:line) { create(:phone_number, workspace:, meta_phone_number_id: "555002") }
  let(:request_endpoint) { "https://graph.facebook.com/v25.0/555002/request_code" }
  let(:verify_endpoint) { "https://graph.facebook.com/v25.0/555002/verify_code" }
  let(:register_endpoint) { "https://graph.facebook.com/v25.0/555002/register" }

  describe ".request_code" do
    it "asks Meta to send the code and records how it was sent" do
      stub = stub_request(:post, request_endpoint)
        .with(headers: { "Authorization" => "Bearer ws-secret" },
              body: { code_method: "SMS", language: "en_US" }.to_json)
        .to_return(status: 200, body: { success: true }.to_json)

      result = described_class.request_code(line, code_method: "sms")

      expect(stub).to have_been_requested.once
      expect(result.ok?).to be(true)
      expect(line.reload).to have_attributes(verification_code_method: "SMS")
      expect(line.verification_requested_at).to be_present
    end

    it "passes the caller's language through to Meta" do
      stub = stub_request(:post, request_endpoint)
        .with(body: { code_method: "VOICE", language: "en_GB" }.to_json)
        .to_return(status: 200, body: {}.to_json)

      expect(described_class.request_code(line, code_method: "VOICE", language: "en_GB").ok?).to be(true)
      expect(stub).to have_been_requested.once
    end

    it "refuses a delivery method Meta doesn't offer" do
      result = described_class.request_code(line, code_method: "carrier pigeon")

      expect(result.ok?).to be(false)
      expect(result.error).to match(/SMS or voice/)
      expect(line.reload.verification_requested_at).to be_nil
      # WebMock's disable_net_connect! proves nothing was attempted.
    end

    it "surfaces Meta's own message and leaves the line untouched on failure" do
      stub_request(:post, request_endpoint)
        .to_return(status: 400, body: { error: { message: "Rate limit hit." } }.to_json)

      result = described_class.request_code(line, code_method: "SMS")

      expect(result.ok?).to be(false)
      expect(result.error).to eq("Rate limit hit.")
      # No stamp on failure: a "code sent" timestamp over a code that was never
      # sent would let the next step past the ordering guard.
      expect(line.reload.verification_requested_at).to be_nil
    end
  end

  describe ".verify_code" do
    before { line.update!(verification_requested_at: 2.minutes.ago, verification_code_method: "SMS") }

    it "verifies then registers — a verified line that can't send is the failure mode" do
      verify = stub_request(:post, verify_endpoint)
        .with(body: { code: "482913" }.to_json)
        .to_return(status: 200, body: { success: true }.to_json)
      register = stub_request(:post, register_endpoint).to_return(status: 200, body: { success: true }.to_json)

      result = described_class.verify_code(line, code: " 482913 ")

      expect(verify).to have_been_requested.once
      expect(register).to have_been_requested.once
      expect(result.ok?).to be(true)
      expect(line.reload.code_verification_status).to eq("VERIFIED")
      expect(line.registered_at).to be_present
    end

    # The whole reason registration is chained here rather than left to a
    # separate button: ownership proven, line still unusable.
    it "reports failure when verification lands but registration doesn't" do
      stub_request(:post, verify_endpoint).to_return(status: 200, body: {}.to_json)
      stub_request(:post, register_endpoint)
        .to_return(status: 400, body: { error: { message: "Something broke.", code: 133_005 } }.to_json)

      result = described_class.verify_code(line, code: "482913")

      expect(result.ok?).to be(false)
      expect(result.error).to match(/two-step verification/)
      # Verification really did happen — the row must not lie about it.
      expect(line.reload.code_verification_status).to eq("VERIFIED")
      expect(line.registered_at).to be_nil
    end

    it "refuses a code for a line nobody requested one for" do
      line.update!(verification_requested_at: nil)

      result = described_class.verify_code(line, code: "482913")

      expect(result.ok?).to be(false)
      expect(result.error).to match(/Request a verification code/)
    end

    it "refuses a blank code without asking Meta" do
      result = described_class.verify_code(line, code: "  ")

      expect(result.ok?).to be(false)
      expect(result.error).to match(/Enter the verification code/)
    end

    it "surfaces Meta's rejection and leaves the line unverified" do
      stub_request(:post, verify_endpoint)
        .to_return(status: 400, body: { error: { message: "Invalid verification code." } }.to_json)

      result = described_class.verify_code(line, code: "000000")

      expect(result.ok?).to be(false)
      expect(result.error).to eq("Invalid verification code.")
      expect(line.reload.code_verification_status).to be_nil
      expect(line.registered_at).to be_nil
    end
  end

  describe "a line with no Meta id" do
    let(:blank_line) { create(:workspace).default_phone_number }

    it "cannot be verified in either direction" do
      expect(described_class.request_code(blank_line, code_method: "SMS").error).to match(/no Meta phone number ID/)
    end
  end

  # The worst way for this gate to be wrong: MOCK_CODE accepted on a real number.
  # Asked of the workspace, a line on a second WABA started taking a code Meta
  # never sent the moment the primary token went away, then marked the customer's
  # number VERIFIED and registered without a single call (roadmap 9i).
  describe "a real line on a second WABA, in a workspace with no primary credentials" do
    let!(:primary) { create(:waba, workspace:, waba_id: "9001", access_token: "primary-token") }
    let(:second) { create(:waba, workspace:, waba_id: "9002", access_token: "second-token", primary: false) }

    before do
      line.update!(waba: second, verification_requested_at: 2.minutes.ago, verification_code_method: "SMS")
      primary.update!(access_token: nil)
      workspace.update!(access_token: nil)
    end

    it "asks Meta on the line's own token instead of accepting the mock code" do
      verify = stub_request(:post, verify_endpoint)
        .with(headers: { "Authorization" => "Bearer second-token" },
              body: { code: described_class::MOCK_CODE }.to_json)
        .to_return(status: 400, body: { error: { message: "Invalid verification code." } }.to_json)

      result = described_class.verify_code(line, code: described_class::MOCK_CODE)

      expect(workspace.reload.live?).to be(false) # the workspace answer, still "mock"
      expect(verify).to have_been_requested.once
      expect(result).to have_attributes(ok?: false, simulated: false, error: "Invalid verification code.")
      expect(line.reload.code_verification_status).to be_nil
      expect(line.registered_at).to be_nil
    end

    it "requests the code from Meta rather than stamping the row and stopping" do
      request = stub_request(:post, request_endpoint)
        .with(headers: { "Authorization" => "Bearer second-token" })
        .to_return(status: 200, body: { success: true }.to_json)

      result = described_class.request_code(line, code_method: "SMS")

      expect(request).to have_been_requested.once
      expect(result).to have_attributes(ok?: true, simulated: false)
    end
  end

  # Same two steps, same ordering, no network — the posture Whatsapp::MockClient
  # sets. A demo workspace must exercise the real code path, including the
  # wrong-code branch.
  describe "a simulated workspace" do
    let(:mock_workspace) { create(:workspace) }
    let(:mock_line) { create(:phone_number, workspace: mock_workspace, meta_phone_number_id: "mock-phone-1") }

    it "walks the flow without touching Meta" do
      requested = described_class.request_code(mock_line, code_method: "SMS")

      expect(requested.ok?).to be(true)
      expect(requested.simulated).to be(true)
      expect(mock_line.reload.verification_requested_at).to be_present

      verified = described_class.verify_code(mock_line, code: described_class::MOCK_CODE)

      expect(verified.ok?).to be(true)
      expect(mock_line.reload).to have_attributes(code_verification_status: "VERIFIED", meta_status: "CONNECTED")
      expect(mock_line.registered_at).to be_present
    end

    it "still rejects the wrong code" do
      described_class.request_code(mock_line, code_method: "SMS")

      result = described_class.verify_code(mock_line, code: "999999")

      expect(result.ok?).to be(false)
      expect(mock_line.reload.registered_at).to be_nil
    end

    it "holds the ordering guard too" do
      result = described_class.verify_code(mock_line, code: described_class::MOCK_CODE)

      expect(result.ok?).to be(false)
      expect(result.error).to match(/Request a verification code/)
    end
  end
end
