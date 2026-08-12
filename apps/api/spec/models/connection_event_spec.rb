require "rails_helper"

# The history exists because a current value cannot answer the question that
# gets asked in production: a WABA that flapped overnight looks perfectly
# healthy by morning, which is when someone asks why the campaign failed.
RSpec.describe ConnectionEvent do
  let(:workspace) { create(:workspace) }

  it "records the first connection with no previous state" do
    waba = create(:waba, workspace:, connection_status: "connected")

    expect(waba.connection_events.sole).to have_attributes(from_status: nil, to_status: "connected")
  end

  it "records both ends of a transition, with Meta's reason" do
    waba = create(:waba, workspace:, connection_status: "connected")

    waba.connection_lost!("Access token expired or invalid.")

    expect(waba.connection_events.recent_first.first)
      .to have_attributes(from_status: "connected", to_status: "connection_lost",
                          reason: "Access token expired or invalid.")
  end

  # The whole point: the flap is still visible after the recovery.
  it "keeps a loss visible after the connection comes back" do
    waba = create(:waba, workspace:, connection_status: "connected")
    waba.connection_lost!("token revoked")
    waba.connection_restored!

    expect(waba.reload.connection_status).to eq("connected")
    expect(waba.connection_events.losses.count).to eq(1)
  end

  # Six different places flip a connection status. Recording in the model is
  # what stops the one that forgot from being invisible.
  it "records a loss flipped through the workspace, not the WABA directly" do
    waba = create(:waba, workspace:, connection_status: "connected")
    workspace.update!(connection_status: "connected")

    workspace.connection_lost!("Meta disabled this account.")

    expect(waba.connection_events.losses.sole.reason).to eq("Meta disabled this account.")
  end

  it "writes nothing when a save leaves the status alone" do
    waba = create(:waba, workspace:, connection_status: "connected")

    expect { waba.update!(name: "Renamed") }.not_to change { waba.connection_events.count }
  end

  # An audit trail is worth having, not worth failing a reconnect over.
  it "never lets a bookkeeping failure break the transition it is recording" do
    waba = create(:waba, workspace:, connection_status: "connected")
    allow(ConnectionEvent).to receive(:create!).and_raise(ActiveRecord::StatementInvalid, "boom")

    expect { waba.connection_lost!("token revoked") }.not_to raise_error
    expect(waba.reload.connection_status).to eq("connection_lost")
  end

  it "refuses a status outside the shared vocabulary" do
    waba = create(:waba, workspace:)

    expect { ConnectionEvent.create!(waba:, workspace:, to_status: "wobbly") }
      .to raise_error(ActiveRecord::RecordInvalid)
  end
end
