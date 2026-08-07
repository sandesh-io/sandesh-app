require "rails_helper"

RSpec.describe Connections::Disconnect do
  let(:workspace) do
    create(:workspace, :live, waba_id: "9001", phone_number_id: "555001", access_token: "ws-secret",
                              connection_status: "connected", token_verified_at: 1.hour.ago)
  end
  let(:unsubscribe) { "https://graph.facebook.com/v25.0/9001/subscribed_apps" }

  it "tells Meta to stop delivering webhooks, then clears the credential" do
    create(:waba, workspace:, waba_id: "9001", access_token: "waba-secret", subscribed_at: 1.day.ago)
    call = stub_request(:delete, unsubscribe).to_return(status: 200, body: { success: true }.to_json)

    result = described_class.call(workspace)

    expect(result.ok?).to be(true)
    expect(result.meta_unsubscribed).to be(true)
    expect(call).to have_been_requested.once
    expect(workspace.reload).to have_attributes(connection_status: "disconnected", access_token: nil,
                                                token_verified_at: nil, connection_error: nil)
    expect(workspace.disconnected_at).to be_present
    expect(workspace.primary_waba).to have_attributes(connection_status: "disconnected", access_token: nil,
                                                      subscribed_at: nil)
  end

  # Disconnecting is "stop sending on my behalf", not "delete my account".
  it "keeps every row the customer built" do
    create(:waba, workspace:, waba_id: "9001", access_token: "waba-secret")
    stub_request(:delete, unsubscribe).to_return(status: 200, body: "{}")
    contact = create(:contact, workspace:)
    Conversation.create!(workspace:, contact:)
    create(:message_template, workspace:)

    expect { described_class.call(workspace) }
      .not_to change { [ Contact.count, Conversation.count, MessageTemplate.count, PhoneNumber.count ] }
    # The ids stay: they are how a reconnect finds this same WABA row instead of
    # creating a second one.
    expect(workspace.reload).to have_attributes(waba_id: "9001", phone_number_id: "555001")
  end

  # The most common reason to press Disconnect is a connection that is already
  # broken. Refusing until Meta agrees would trap the customer in a connection
  # they asked to end, still holding credentials they want gone.
  it "disconnects locally even when Meta refuses the unsubscribe" do
    create(:waba, workspace:, waba_id: "9001", access_token: "waba-secret")
    stub_request(:delete, unsubscribe)
      .to_return(status: 400, body: { error: { message: "Session has expired.", code: 190 } }.to_json)

    result = described_class.call(workspace)

    expect(result.ok?).to be(true)
    expect(result.meta_unsubscribed).to be(false)
    expect(workspace.reload).to have_attributes(connection_status: "disconnected", access_token: nil)
  end

  it "disconnects when Meta can't be reached at all" do
    create(:waba, workspace:, waba_id: "9001", access_token: "waba-secret")
    stub_request(:delete, unsubscribe).to_timeout

    expect(described_class.call(workspace).ok?).to be(true)
    expect(workspace.reload.connection_status).to eq("disconnected")
  end

  it "unsubscribes a workspace connected through the legacy columns alone" do
    call = stub_request(:delete, unsubscribe).to_return(status: 200, body: "{}")

    expect(described_class.call(workspace).meta_unsubscribed).to be(true)
    expect(call).to have_been_requested.once
  end

  it "opens no socket for a simulated connection" do
    mock_workspace = create(:workspace)
    Meta::MockEmbeddedSignup.call(workspace: mock_workspace)

    result = described_class.call(mock_workspace.reload)

    expect(result.ok?).to be(true)
    expect(result.meta_unsubscribed).to be(false)
    expect(mock_workspace.reload).to have_attributes(connection_status: "disconnected", access_token: nil)
  end

  it "refuses a workspace with nothing to disconnect" do
    result = described_class.call(create(:workspace))

    expect(result.ok?).to be(false)
    expect(result.error).to eq(described_class::ALREADY)
  end

  it "refuses to disconnect twice" do
    create(:waba, workspace:, waba_id: "9001", access_token: "waba-secret")
    stub_request(:delete, unsubscribe).to_return(status: 200, body: "{}")
    described_class.call(workspace)

    expect(described_class.call(workspace.reload).ok?).to be(false)
  end

  describe "what a disconnect must survive" do
    before do
      create(:waba, workspace:, waba_id: "9001", access_token: "waba-secret")
      stub_request(:delete, unsubscribe).to_return(status: 200, body: "{}")
      described_class.call(workspace)
    end

    # A deliberate disconnect is not an alarm, and nothing that clears alarms
    # may quietly undo the customer's decision.
    it "isn't lifted by a successful health probe" do
      expect(workspace.reload.connection_restored!).to be(false)
      expect(workspace.reload.connection_status).to eq("disconnected")
    end
  end
end
