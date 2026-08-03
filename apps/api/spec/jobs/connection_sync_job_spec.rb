require "rails_helper"

RSpec.describe ConnectionSyncJob do
  describe "a live workspace" do
    let(:workspace) { create(:workspace, :live, waba_id: "9001", phone_number_id: "555001", access_token: "ws-secret") }

    def stub_numbers(rows)
      stub_request(:get, %r{graph\.facebook\.com/v25\.0/9001/phone_numbers})
        .to_return(status: 200, body: { data: rows }.to_json)
    end

    def stub_templates(templates = [])
      stub_request(:get, %r{graph\.facebook\.com/v25\.0/9001/message_templates})
        .to_return(status: 200, body: { data: templates }.to_json)
    end

    def stub_profile
      stub_request(:get, %r{graph\.facebook\.com/v25\.0/555001/whatsapp_business_profile})
        .to_return(status: 200, body: { data: [ { about: "Fresh coffee", vertical: "RETAIL" } ] }.to_json)
    end

    def stub_register(id = "555001", status: 200, body: { success: true })
      stub_request(:post, "https://graph.facebook.com/v25.0/#{id}/register")
        .to_return(status:, body: body.to_json)
    end

    it "syncs numbers, registers them on the Cloud API, imports templates and stores the profile" do
      stub_numbers([ { id: "555001", display_phone_number: "+61 400 111 111", verified_name: "Bright Coffee",
                       quality_rating: "GREEN", status: "CONNECTED" } ])
      register = stub_register
      stub_templates
      stub_profile

      described_class.perform_now(workspace.id)

      # A number can be synced, visible and quality-rated and still unable to
      # send a single message until /register succeeds.
      expect(register).to have_been_requested.once
      line = workspace.phone_numbers.find_by(meta_phone_number_id: "555001")
      expect(line.registered_at).to be_present
      expect(line.meta_status).to eq("CONNECTED")

      ws = workspace.reload
      expect(ws.meta_business_profile).to include("about" => "Fresh coffee")
      expect(ws.token_verified_at).to be_present
      expect(ws.connection_error).to be_nil
    end

    it "is idempotent: a second run registers nothing again" do
      stub_numbers([ { id: "555001", display_phone_number: "+61 400 111 111", status: "CONNECTED" } ])
      register = stub_register
      stub_templates
      stub_profile

      described_class.perform_now(workspace.id)
      described_class.perform_now(workspace.id)

      expect(register).to have_been_requested.once
    end

    it "keeps the numbers it did sync when registration fails, and explains why" do
      stub_numbers([ { id: "555001", display_phone_number: "+61 400 111 111", status: "CONNECTED" } ])
      stub_register(status: 400, body: { error: { message: "PIN mismatch", code: 133_005 } })
      stub_templates
      stub_profile

      described_class.perform_now(workspace.id)

      expect(workspace.phone_numbers.find_by(meta_phone_number_id: "555001").registered_at).to be_nil
      # Still connected — one unregistered line is not a broken connection.
      expect(workspace.reload.connection_state).to eq("connected")
      expect(workspace.connection_error).to match(/two-step verification PIN/)
    end

    it "does not lose the numbers because the template import failed" do
      stub_numbers([ { id: "555001", display_phone_number: "+61 400 111 111", status: "CONNECTED" } ])
      stub_register
      stub_request(:get, %r{graph\.facebook\.com/v25\.0/9001/message_templates})
        .to_return(status: 400, body: { error: { message: "Rate limited" } }.to_json)
      stub_profile

      described_class.perform_now(workspace.id)

      expect(workspace.phone_numbers.find_by(meta_phone_number_id: "555001")).to be_present
      expect(workspace.reload.connection_error).to be_present
    end
  end

  describe "a simulated connection" do
    let(:workspace) { create(:workspace) }

    it "marks the fabricated line usable without calling Meta" do
      Meta::MockEmbeddedSignup.call(workspace:)

      described_class.perform_now(workspace.id)

      line = workspace.reload.default_phone_number
      expect(line.registered_at).to be_present
      expect(line.meta_status).to eq("CONNECTED")
      expect(workspace.token_verified_at).to be_present
    end
  end

  it "does nothing for a workspace that no longer exists" do
    expect { described_class.perform_now(-1) }.not_to raise_error
  end
end
