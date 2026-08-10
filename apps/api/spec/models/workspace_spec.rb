require "rails_helper"

RSpec.describe Workspace do
  describe "default phone number sync" do
    it "creates the default row on create, mirroring the legacy columns" do
      ws = create(:workspace, :live, business_phone_number: "+61 400 000 001")

      expect(ws.default_phone_number).to have_attributes(
        meta_phone_number_id: ws.phone_number_id,
        display_phone_number: "+61 400 000 001"
      )
    end

    it "keeps the row in sync when the connection settings change" do
      ws = create(:workspace)
      expect(ws.default_phone_number.meta_phone_number_id).to be_nil

      ws.update!(phone_number_id: "555777")
      expect(ws.default_phone_number.meta_phone_number_id).to eq("555777")
    end

    it "self-heals a missing default row instead of returning nil" do
      ws = create(:workspace)
      ws.phone_numbers.delete_all

      expect(ws.reload.default_phone_number).to be_present
    end

    # Go-live safety: windows earned on the old (often simulated) line have no
    # counterpart at Meta — a free-form send into one would 131047.
    it "clears the line's conversation windows when re-pointed at a different Meta number" do
      ws = create(:workspace)
      contact = create(:contact, workspace: ws, last_inbound_at: 1.hour.ago)
      convo = ws.conversations.create!(contact:)
      expect(convo.window_open?).to be(true)

      ws.update!(phone_number_id: "PN-REAL")

      expect(convo.reload.window_open?).to be(false)
      expect(convo.last_inbound_at).to be_nil
    end

    it "leaves windows alone when only the display number changes" do
      ws = create(:workspace)
      contact = create(:contact, workspace: ws, last_inbound_at: 1.hour.ago)
      convo = ws.conversations.create!(contact:)

      ws.update!(business_phone_number: "+61 400 111 222")

      expect(convo.reload.window_open?).to be(true)
    end
  end

  describe "#live?" do
    it "is mock until credentials resolve" do
      expect(create(:workspace).live?).to be(false)
    end

    it "goes live the moment credentials resolve — no switch to flip" do
      expect(create(:workspace, :live).live?).to be(true)
    end

    it "goes live from env credentials alone" do
      workspace = create(:workspace)
      with_env("WHATSAPP_ACCESS_TOKEN" => "t", "WHATSAPP_PHONE_NUMBER_ID" => "1") do
        expect(workspace.live?).to be(true)
      end
    end

    it "stays mock when pinned with force_mock despite credentials" do
      expect(create(:workspace, :live, force_mock: true).live?).to be(false)
    end

    # The exposure the env-fallback gate closes: a stranger's signup must never
    # inherit the `.env` business's connection and start sending on its number.
    it "does not go live on env credentials that belong to another workspace" do
      owner = create(:workspace)
      stranger = create(:workspace)
      with_env("WHATSAPP_ACCESS_TOKEN" => "t", "WHATSAPP_PHONE_NUMBER_ID" => "1",
               "WHATSAPP_ENV_WORKSPACE_ID" => owner.id.to_s) do
        expect(owner.live?).to be(true)
        expect(stranger.live?).to be(false)
        expect(Whatsapp::Client.for(stranger.default_phone_number)).to be_a(Whatsapp::MockClient)
      end
    end
  end

  describe "mode column" do
    it "is kept in sync with the derived state on save" do
      workspace = create(:workspace)
      expect(workspace.mode).to eq("mock")

      workspace.update!(access_token: "t", phone_number_id: "123")
      expect(workspace.reload.mode).to eq("live")

      workspace.update!(force_mock: true)
      expect(workspace.reload.mode).to eq("mock")
    end

    it "cannot claim live while unconfigured (the silent-mock lie)" do
      workspace = create(:workspace)
      workspace.update!(mode: "live") # stored intent is overruled by derivation
      expect(workspace.reload.mode).to eq("mock")
    end
  end

  it "encrypts the access token at rest" do
    workspace = create(:workspace, access_token: "EAAG-super-secret")
    raw = described_class.connection.select_value(
      described_class.sanitize_sql([ "SELECT access_token FROM workspaces WHERE id = ?", workspace.id ])
    )
    expect(raw).not_to include("EAAG-super-secret")
    expect(workspace.reload.access_token).to eq("EAAG-super-secret")
  end

  it "rejects two workspaces claiming the same phone number id" do
    create(:workspace, phone_number_id: "PN1")
    expect { create(:workspace, phone_number_id: "PN1") }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  describe "#connection_state" do
    it "is not_connected for a brand-new workspace" do
      expect(create(:workspace).connection_state).to eq("not_connected")
    end

    # The ENV-credential workspace of docs/GO_LIVE.md never runs Embedded Signup,
    # so its stored status stays at the default forever. Reading the column
    # directly would tell a live, sending workspace it isn't connected.
    it "derives connected from resolved credentials when nothing asserted otherwise" do
      workspace = create(:workspace, :live)

      expect(workspace.connection_status).to eq("not_connected")
      expect(workspace.connection_state).to eq("connected")
    end

    it "trusts an asserted status over what the columns look like" do
      workspace = create(:workspace, :live)
      workspace.connection_lost!("Access token expired")

      # The credentials are still on the row — reconnecting must not cost the
      # customer their contacts, threads or templates.
      expect(workspace.reload.access_token).to be_present
      expect(workspace.connection_state).to eq("connection_lost")
      expect(workspace.token_verified_at).to be_nil
    end

    it "treats an explicit demo choice as onboarded" do
      workspace = create(:workspace, force_mock: true)

      expect(workspace.connection_state).to eq("not_connected")
      expect(workspace.needs_onboarding?).to be(false)
    end
  end

  # Dependent-destroy runs in declaration order and the asset graph adds two
  # more FKs to get wrong: wabas point at meta_businesses, phone_numbers point
  # at wabas. Out of order, the workspace row delete dies on an FK.
  it "tears down businesses, WABAs and lines in FK-safe order" do
    workspace = create(:workspace, :live)
    business = create(:meta_business, workspace:)
    waba = create(:waba, workspace:, meta_business: business)
    create(:phone_number, workspace:, waba:)

    expect { workspace.destroy! }
      .to change(Waba, :count).by(-1)
      .and change(MetaBusiness, :count).by(-1)
      .and change(PhoneNumber, :count).by(-2)
  end

  it "keeps one two-step PIN, because Meta asks for the same one again" do
    workspace = create(:workspace)

    pin = workspace.two_step_pin!

    expect(pin).to match(/\A\d{6}\z/)
    expect(workspace.two_step_pin!).to eq(pin)
  end

  # Meta rates quality per LINE. The workspaces column is a single-number-era
  # leftover, and the dashboard must never be able to contradict the line table
  # underneath it.
  describe "#derived_quality_rating" do
    let(:workspace) { create(:workspace) }

    def line(rating, registered: true)
      create(:phone_number, workspace:, quality_rating: rating,
                            registered_at: registered ? Time.current : nil)
    end

    it "takes the worst rating across the registered lines" do
      line("GREEN")
      line("RED")
      line("YELLOW")

      expect(workspace.derived_quality_rating).to eq("RED")
    end

    it "ignores lines that cannot send — an unregistered number rates nothing the customer is doing" do
      line("GREEN")
      line("RED", registered: false)

      expect(workspace.derived_quality_rating).to eq("GREEN")
    end

    it "says UNKNOWN rather than inventing a rating when Meta has rated nothing" do
      line(nil)

      expect(workspace.derived_quality_rating).to eq("UNKNOWN")
    end

    it "contradicts the stale column rather than repeating it" do
      workspace.update!(quality_rating: "GREEN") # the leftover, still written elsewhere
      line("RED")

      expect(workspace.derived_quality_rating).to eq("RED")
    end
  end
end
