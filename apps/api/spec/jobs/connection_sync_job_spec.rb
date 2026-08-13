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

    # The two WABA-node reads are deliberately separate requests: an unknown
    # name in `fields=` fails the whole call with error 100, so a wrong guess
    # about the tier field must not be able to take verification with it.
    def stub_verification(status: "verified", http: 200)
      body = http == 200 ? { id: "9001", business_verification_status: status } : { error: { message: "(#100) bad field" } }
      stub_request(:get, %r{graph\.facebook\.com/v25\.0/9001\?fields=business_verification_status})
        .to_return(status: http, body: body.to_json)
    end

    def stub_tier(tier: "TIER_10K", http: 200)
      body = http == 200 ? { id: "9001", whatsapp_business_manager_messaging_limit: tier } : { error: { message: "(#100) bad field" } }
      stub_request(:get, %r{graph\.facebook\.com/v25\.0/9001\?fields=whatsapp_business_manager_messaging_limit})
        .to_return(status: http, body: body.to_json)
    end

    before do
      stub_verification
      stub_tier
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

    # Meta's five dashboard signals include business verification, and nothing
    # ever wrote it before this — the column held its "unknown" default forever.
    describe "business verification" do
      let!(:business) { create(:meta_business, workspace:, meta_business_id: "BM-1") }
      let!(:waba) { create(:waba, workspace:, waba_id: "9001", meta_business: business) }

      before do
        stub_numbers([ { id: "555001", display_phone_number: "+61 400 111 111", status: "CONNECTED" } ])
        stub_register
        stub_templates
        stub_profile
      end

      it "records what Meta reports on the business node and stamps when it passed" do
        described_class.perform_now(workspace.id)

        business.reload
        expect(business.verification_status).to eq("verified")
        expect(business.verified_at).to be_present
      end

      it "keeps Meta's own vocabulary rather than collapsing it to “pending”" do
        stub_verification(status: "PENDING_NEED_MORE_INFO") # Meta ships this enum in both cases

        described_class.perform_now(workspace.id)

        business.reload
        expect(business.verification_status).to eq("pending_need_more_info")
        # The distinction that matters: Meta is waiting on the CUSTOMER here.
        expect(business).to be_verification_action_required
        expect(business.verified_at).to be_nil
      end

      it "leaves the last known answer alone when Meta returns a status we don't model" do
        business.update!(verification_status: "verified")
        stub_verification(status: "SOMETHING_NEW")

        described_class.perform_now(workspace.id)

        expect(business.reload.verification_status).to eq("verified")
      end

      it "reports the failure without costing the customer the rest of the sync" do
        stub_verification(http: 400)

        described_class.perform_now(workspace.id)

        expect(workspace.phone_numbers.find_by(meta_phone_number_id: "555001").registered_at).to be_present
        expect(workspace.reload.connection_error).to match(/Business verification/)
      end

      it "does not treat verification as Meta's policy review of the WABA" do
        described_class.perform_now(workspace.id)

        # Different axis, different failure: a verified business can still be
        # under review, and being un-reviewed is not being verified.
        expect(waba.reload.account_review_status).to be_nil
      end
    end

    describe "messaging tier" do
      let!(:waba) { create(:waba, workspace:, waba_id: "9001") }

      before do
        stub_numbers([ { id: "555001", display_phone_number: "+61 400 111 111", status: "CONNECTED" } ])
        stub_register
        stub_templates
        stub_profile
      end

      it "bootstraps the tier for a WABA that connected before we saw a webhook" do
        described_class.perform_now(workspace.id)

        waba.reload
        expect(waba.messaging_tier).to eq("TIER_10K")
        expect(waba.messaging_tier_label).to eq("10K customers/24h")
        # Left NULL on purpose: that column anchors the WEBHOOK's ordering, and
        # stamping our read time into it would make the next push look stale.
        expect(waba.capability_updated_at).to be_nil
      end

      it "never overwrites a tier Meta pushed us — the webhook is the source of truth" do
        waba.update!(messaging_tier: "TIER_100K", capability_updated_at: 1.hour.ago)
        request = stub_tier(tier: "TIER_250")

        described_class.perform_now(workspace.id)

        expect(waba.reload.messaging_tier).to eq("TIER_100K")
        expect(request).not_to have_been_requested
      end

      it "costs nothing else when Meta rejects the field name" do
        stub_tier(http: 400)

        described_class.perform_now(workspace.id)

        expect(waba.reload.messaging_tier).to be_nil
        # Not surfaced: the webhook delivers this anyway, and the field is not on
        # every API version.
        expect(workspace.reload.connection_error).to be_nil
      end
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

    # Mock mode is a faithful simulation, not a flattering one — a fresh account
    # nobody has verified sits at Meta's entry tier.
    it "simulates the entry tier and an unverified business rather than a rosy one" do
      Meta::MockEmbeddedSignup.call(workspace:)

      described_class.perform_now(workspace.id)

      expect(workspace.reload.primary_waba.messaging_tier).to eq("TIER_250")
      expect(workspace.meta_businesses.map(&:verification_status)).to all(eq("not_verified"))
    end
  end

  # Asked of the workspace alone, a tenant whose primary token had gone while a
  # second WABA still held its own fell into sync_simulated — which stamps every
  # line registered / VERIFIED / CONNECTED, fabricating state onto a line Meta
  # knows is real (roadmap 9i).
  describe "a workspace whose primary token has gone while a second WABA still holds one" do
    let(:workspace) { create(:workspace, :live, waba_id: "9001", phone_number_id: "555001", access_token: nil) }
    let!(:primary) { create(:waba, workspace:, waba_id: "9001", access_token: nil) }
    let!(:second) { create(:waba, workspace:, waba_id: "9002", access_token: "second-token", primary: false) }
    let!(:line) { create(:phone_number, workspace:, waba: second, meta_phone_number_id: "555888") }

    before do
      # Out of the way: the default line resolves through the dead primary, and
      # what happens to a line with no credentials anywhere is PhoneNumber#live?'s
      # question, not this job's.
      workspace.default_phone_number.update!(registered_at: 1.day.ago)
      stub_request(:get, %r{graph\.facebook\.com/v25\.0/9002/phone_numbers})
        .to_return(status: 200, body: { data: [ { id: "555888", display_phone_number: "+61 400 222 222",
                                                  status: "CONNECTED" } ] }.to_json)
      stub_request(:get, %r{graph\.facebook\.com/v25\.0/555888/whatsapp_business_profile})
        .to_return(status: 200, body: { data: [ { about: "The second account" } ] }.to_json)
      # Everything that still resolves through the dead primary credentials fails,
      # which is the honest answer for it.
      stub_request(:get, %r{graph\.facebook\.com/v25\.0/9001})
        .to_return(status: 401, body: { error: { message: "Invalid OAuth access token", code: 190 } }.to_json)
    end

    it "registers the live line against Meta instead of fabricating the row" do
      register = stub_request(:post, "https://graph.facebook.com/v25.0/555888/register")
        .with(headers: { "Authorization" => "Bearer second-token" })
        .to_return(status: 200, body: { success: true }.to_json)

      described_class.perform_now(workspace.id)

      expect(register).to have_been_requested.once
      expect(line.reload.registered_at).to be_present
      # sync_simulated's blanket stamp would have invented all three of these.
      expect(line.code_verification_status).to be_nil
      expect(line.quality_rating).to be_nil
      expect(second.reload.messaging_tier).to be_nil
    end

    it "reads the second account's profile for real and reports the dead primary" do
      stub_request(:post, "https://graph.facebook.com/v25.0/555888/register")
        .to_return(status: 200, body: { success: true }.to_json)

      described_class.perform_now(workspace.id)

      expect(line.reload.meta_business_profile).to include("about" => "The second account")
      expect(workspace.reload.connection_error).to match(/9001/)
    end

    # token_verified_at is proof of reach for the credentials the WORKSPACE
    # resolves. A run that only got through on a second WABA's token says nothing
    # about the primary one, and stamping it here would hide a dead primary from
    # every staleness check that reads the column.
    it "does not claim the workspace's own token was verified" do
      stub_request(:post, "https://graph.facebook.com/v25.0/555888/register")
        .to_return(status: 200, body: { success: true }.to_json)

      described_class.perform_now(workspace.id)

      expect(workspace.reload.token_verified_at).to be_nil
    end
  end

  it "does nothing for a workspace that no longer exists" do
    expect { described_class.perform_now(-1) }.not_to raise_error
  end
end
