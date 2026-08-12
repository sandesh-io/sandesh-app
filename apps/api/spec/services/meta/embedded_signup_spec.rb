require "rails_helper"

RSpec.describe Meta::EmbeddedSignup do
  let(:workspace) { create(:workspace) }
  let(:waba_id) { "77770001" }
  let(:phone_number_id) { "88880001" }

  before do
    ENV["META_APP_ID"] = "app-123"
    ENV["META_APP_SECRET"] = "app-secret"
  end

  after do
    ENV.delete("META_APP_ID")
    ENV.delete("META_APP_SECRET")
  end

  def stub_exchange(token: "BISU-token")
    stub_request(:get, "https://graph.facebook.com/v25.0/oauth/access_token")
      .with(query: { client_id: "app-123", client_secret: "app-secret", code: "one-time-code" })
      .to_return(status: 200, body: { access_token: token }.to_json)
  end

  def stub_debug_token(scopes: Meta::EmbeddedSignup::REQUIRED_SCOPES, targets: [ "77770001" ], valid: true)
    stub_request(:get, "https://graph.facebook.com/v25.0/debug_token")
      .with(query: { input_token: "BISU-token" })
      .to_return(status: 200, body: {
        data: {
          is_valid: valid,
          user_id: "sysuser-9",
          scopes:,
          granular_scopes: [ { scope: "whatsapp_business_management", target_ids: targets } ]
        }
      }.to_json)
  end

  def stub_waba
    stub_request(:get, "https://graph.facebook.com/v25.0/#{waba_id}")
      .with(query: hash_including("fields"))
      .to_return(status: 200, body: {
        id: waba_id,
        name: "Bright Coffee WABA",
        account_review_status: "APPROVED",
        owner_business_info: { id: "biz-42", name: "Bright Coffee Pty Ltd" }
      }.to_json)
  end

  def stub_subscribe
    stub_request(:post, "https://graph.facebook.com/v25.0/#{waba_id}/subscribed_apps")
      .to_return(status: 200, body: { success: true }.to_json)
  end

  def run
    described_class.call(workspace:, code: "one-time-code", waba_id:, phone_number_id:)
  end

  it "exchanges the code, subscribes the WABA to webhooks and connects the workspace" do
    stub_exchange
    stub_debug_token
    stub_waba
    subscribe = stub_subscribe

    result = run

    expect(result.ok?).to be(true)
    # Without this subscription Meta never delivers a webhook for the customer's
    # WABA — the connection would look perfect and the inbox would stay empty.
    expect(subscribe).to have_been_requested.once

    ws = workspace.reload
    expect(ws).to have_attributes(
      access_token: "BISU-token",
      waba_id: waba_id,
      phone_number_id: phone_number_id,
      meta_business_id: "biz-42",
      meta_business_name: "Bright Coffee Pty Ltd",
      meta_system_user_id: "sysuser-9",
      account_review_status: "APPROVED",
      token_source: "embedded_signup",
      connection_status: "connected",
      force_mock: false
    )
    expect(ws.connected_at).to be_present
    expect(ws.connection_error).to be_nil
    # The default line mirrors the new Meta id, so inbound webhooks route from
    # the first message rather than after the first sync.
    expect(ws.default_phone_number.meta_phone_number_id).to eq(phone_number_id)
  end

  # Dual-write: the asset graph AND the legacy columns, which stay authoritative
  # in this phase (docs/ASSET_GRAPH.md).
  describe "the asset graph" do
    before do
      stub_exchange
      stub_debug_token
      stub_waba
      stub_subscribe
    end

    it "records the business, the WABA and the token that belongs to it" do
      run

      waba = workspace.reload.primary_waba
      expect(waba).to have_attributes(
        waba_id: waba_id,
        name: "Bright Coffee WABA",
        access_token: "BISU-token",
        token_source: "embedded_signup",
        meta_system_user_id: "sysuser-9",
        account_review_status: "APPROVED",
        connection_status: "connected"
      )
      # Only set because the subscribed_apps call succeeded — without it Meta
      # never delivers a webhook for this WABA.
      expect(waba.subscribed_at).to be_present
      expect(waba.meta_business).to have_attributes(meta_business_id: "biz-42", name: "Bright Coffee Pty Ltd")
    end

    it "points every line on the workspace at the new WABA" do
      run

      lines = workspace.reload.phone_numbers
      expect(lines).to be_present
      expect(lines.map(&:waba_id).uniq).to eq([ workspace.primary_waba.id ])
    end

    it "resolves the send token through the WABA" do
      run

      expect(workspace.reload.credentials.access_token).to eq("BISU-token")
    end

    it "reconnects onto the same WABA row rather than a second one" do
      run
      run

      expect(workspace.reload.wabas.count).to eq(1)
    end
  end

  # "Token expiry → Connection Lost → reconnect without data loss." The customer
  # re-runs Embedded Signup on a workspace that already has history; every row
  # they built has to still be there afterwards.
  describe "reconnecting after a connection loss" do
    before do
      stub_exchange
      stub_debug_token
      stub_waba
      stub_subscribe
      run
      workspace.reload.connection_lost!("Session has expired.")
    end

    it "updates the existing WABA row in place" do
      original = workspace.reload.primary_waba

      expect { run }.not_to change { Waba.count }
      expect(workspace.reload.primary_waba.id).to eq(original.id)
      expect(workspace.primary_waba.access_token).to eq("BISU-token")
    end

    it "clears the alarm on both the workspace and the WABA row" do
      run

      expect(workspace.reload).to have_attributes(connection_status: "connected", connection_error: nil)
      expect(workspace.primary_waba).to have_attributes(connection_status: "connected", connection_error: nil)
    end

    # The date this customer first connected is the one thing a reconnect could
    # silently destroy — and a revoked token is exactly when nobody is looking.
    it "keeps the original connected_at and records the reconnect separately" do
      first_connected = workspace.reload.connected_at
      waba_connected = workspace.primary_waba.connected_at
      expect(first_connected).to be_present

      travel_to(1.hour.from_now) { run }

      expect(workspace.reload.connected_at).to be_within(1.second).of(first_connected)
      expect(workspace.reconnected_at).to be > first_connected
      expect(workspace.primary_waba.connected_at).to be_within(1.second).of(waba_connected)
      expect(workspace.primary_waba.reconnected_at).to be > waba_connected
    end

    it "leaves the customer's contacts, threads and templates untouched" do
      contact = create(:contact, workspace:)
      conversation = Conversation.create!(workspace:, contact:)
      template = create(:message_template, workspace:)

      expect { run }.not_to change { [ Contact.count, Conversation.count, MessageTemplate.count ] }
      expect(contact.reload.opt_in_status).to eq("opted_in")
      expect(conversation.reload.workspace_id).to eq(workspace.id)
      expect(template.reload.status).to eq("approved")
    end

    # claim_conflict compares against OTHER tenants only. If it didn't exclude
    # self, the reconnect would be refused as a cross-tenant claim on the ids the
    # workspace already legitimately holds — the failure mode is a customer who
    # can never recover from a revoked token.
    it "doesn't refuse the workspace its own WABA and phone number" do
      expect(workspace.reload).to have_attributes(waba_id: waba_id, phone_number_id: phone_number_id)
      expect(workspace.phone_numbers.where(meta_phone_number_id: phone_number_id)).to exist

      expect(run.ok?).to be(true)
    end
  end

  it "queues the initial sync" do
    stub_exchange
    stub_debug_token
    stub_waba
    stub_subscribe

    expect { run }.to have_enqueued_job(ConnectionSyncJob).with(workspace.id)
  end

  describe "trusting the browser's claims" do
    # The waba_id and phone_number_id arrive from the customer's browser. Without
    # the debug_token check, any signed-in user could POST a stranger's WABA id
    # and read their templates and numbers.
    it "refuses a WABA the token was never granted" do
      stub_exchange
      stub_debug_token(targets: [ "99990000" ])
      waba = stub_waba

      result = run

      expect(result.ok?).to be(false)
      expect(result.error).to match(/doesn't grant access/)
      expect(waba).not_to have_been_requested
      expect(workspace.reload.access_token).to be_nil
    end

    it "refuses a token with no granular scopes to check against" do
      stub_exchange
      stub_debug_token(targets: [])

      expect(run.ok?).to be(false)
      expect(workspace.reload.access_token).to be_nil
    end

    it "refuses a token missing a required permission" do
      stub_exchange
      stub_debug_token(scopes: [ "whatsapp_business_messaging" ])

      result = run

      expect(result.error).to match(/missing permissions/)
      expect(workspace.reload.access_token).to be_nil
    end

    it "refuses a token Meta reports as invalid" do
      stub_exchange
      stub_debug_token(valid: false)

      expect(run.ok?).to be(false)
      expect(workspace.reload.access_token).to be_nil
    end
  end

  describe "cross-tenant claims" do
    it "refuses a phone number another workspace already holds" do
      other = create(:workspace)
      create(:phone_number, workspace: other, meta_phone_number_id: phone_number_id)

      result = run

      expect(result.error).to match(/already connected to another/)
      # Rejected before any network call: nothing is spent on a doomed exchange.
      expect(workspace.reload.access_token).to be_nil
      expect(workspace.connection_status).to eq("not_connected")
    end

    it "refuses a WABA another workspace already holds" do
      create(:workspace, waba_id: waba_id)

      expect(run.error).to match(/already connected to another/)
    end

    it "refuses a WABA another workspace holds in the asset graph" do
      create(:waba, workspace: create(:workspace), waba_id: waba_id)

      expect(run.error).to match(/already connected to another/)
      expect(workspace.reload.access_token).to be_nil
    end
  end

  # Meta enforces its rolling onboarding cap at the END of the browser flow,
  # with an opaque Graph error, after the customer has already built a Business
  # Portfolio and verified a number. Refusing up front is the whole point.
  describe "Meta's onboarding cap" do
    def fill_the_window
      Onboarding::Capacity.limit.times { create(:waba, connected_at: 1.day.ago) }
    end

    it "refuses a new connection with copy naming when a slot reopens" do
      fill_the_window

      result = run

      expect(result.ok?).to be(false)
      expect(result.error).to include("Meta allows")
      expect(result.error).to include((1.day.ago + 7.days).strftime("%-d %b %Y"))
      # Refused before the token exchange: no Graph call is stubbed, and
      # WebMock would raise if one were attempted.
      expect(workspace.reload.connection_status).to eq("not_connected")
      expect(workspace.access_token).to be_nil
    end

    # Blocking a reconnect would strand a paying customer on a dead token
    # because unrelated tenants happened to sign up this week.
    it "lets a workspace recovering from a connection loss through" do
      workspace.update!(connection_status: "connection_lost", connected_at: 60.days.ago)
      create(:waba, workspace:, waba_id:, connected_at: 60.days.ago)
      fill_the_window
      stub_exchange
      stub_debug_token
      stub_waba
      stub_subscribe

      expect(run.ok?).to be(true)
    end
  end

  describe "failures" do
    it "leaves no partial credentials when the WABA lookup fails" do
      stub_exchange
      stub_debug_token
      stub_request(:get, "https://graph.facebook.com/v25.0/#{waba_id}")
        .with(query: hash_including("fields"))
        .to_return(status: 400, body: { error: { message: "Unsupported get request", code: 100 } }.to_json)

      result = run

      expect(result.ok?).to be(false)
      ws = workspace.reload
      expect(ws.access_token).to be_nil
      expect(ws.waba_id).to be_nil
      expect(ws.connection_status).to eq("not_connected")
      expect(ws.connection_error).to match(/Unsupported get request/)
    end

    it "leaves a working connection connected when a RECONNECT fails" do
      workspace.update!(access_token: "old-token", waba_id: "old-waba", connection_status: "connected")
      stub_request(:get, "https://graph.facebook.com/v25.0/oauth/access_token")
        .with(query: hash_including({}))
        .to_return(status: 400, body: { error: { message: "Invalid verification code format." } }.to_json)

      result = run

      expect(result.ok?).to be(false)
      ws = workspace.reload
      # A failed reconnect is not a disconnection — the old credentials still send.
      expect(ws.access_token).to eq("old-token")
      expect(ws.connection_status).to eq("connected")
      expect(ws.connection_error).to match(/Invalid verification code/)
    end

    it "refuses to run at all without a Meta app configured" do
      ENV.delete("META_APP_ID")

      expect(run.error).to match(/isn't configured/)
    end
  end
end
