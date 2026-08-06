require "rails_helper"
require Rails.root.join("db/migrate/20260806120000_create_asset_graph.rb")

# The backfill half of CreateAssetGraph, exercised on its own: the tables are
# already there in the test schema, so only the data step is re-run. It has to
# be idempotent (a re-run finds its own rows) and it has to leave a connected
# workspace with exactly one primary WABA and no orphan lines — those are the
# acceptance criteria the migration ships against.
RSpec.describe CreateAssetGraph, "backfill" do
  around { |example| ActiveRecord::Migration.suppress_messages { example.run } }

  def backfill!
    described_class.new.send(:backfill!)
  end

  # A workspace shaped the way the pre-asset-graph code left it: credentials on
  # the columns, no WABA row.
  def legacy_workspace(**overrides)
    create(:workspace, :live, **overrides)
  end

  it "gives a connected workspace one primary WABA and a business, losing nothing" do
    workspace = legacy_workspace(
      waba_id: "WABA-LEGACY",
      meta_business_id: "biz-legacy",
      meta_business_name: "Bright Coffee Pty Ltd",
      meta_system_user_id: "sysuser-1",
      account_review_status: "APPROVED",
      token_source: "embedded_signup",
      connection_status: "connected",
      connected_at: 2.days.ago
    )

    backfill!

    waba = workspace.reload.primary_waba
    expect(waba).to have_attributes(
      waba_id: "WABA-LEGACY",
      access_token: workspace.access_token,
      token_source: "embedded_signup",
      meta_system_user_id: "sysuser-1",
      account_review_status: "APPROVED",
      connection_status: "connected"
    )
    # Meta::EmbeddedSignup only persists after subscribed_apps succeeds, so an
    # embedded-signup connection was subscribed as of the moment it connected.
    expect(waba.subscribed_at).to be_within(1.second).of(workspace.connected_at)
    expect(waba.meta_business).to have_attributes(meta_business_id: "biz-legacy", name: "Bright Coffee Pty Ltd")
  end

  it "points every existing line at the backfilled WABA" do
    workspace = legacy_workspace(waba_id: "WABA-LEGACY")
    extra = create(:phone_number, workspace:)
    workspace.phone_numbers.update_all(waba_id: nil)

    backfill!

    waba = workspace.reload.primary_waba
    expect(workspace.phone_numbers.count).to eq(2)
    expect(workspace.phone_numbers.map(&:waba_id).uniq).to eq([ waba.id ])
    expect(extra.reload.waba).to eq(waba)
  end

  it "is idempotent — a second run finds its own rows" do
    workspace = legacy_workspace(waba_id: "WABA-LEGACY", meta_business_id: "biz-legacy")

    backfill!
    expect { backfill! }.not_to change { [ Waba.count, MetaBusiness.count ] }
    expect(workspace.reload.wabas.count).to eq(1)
  end

  it "skips a workspace that never connected" do
    create(:workspace)

    expect { backfill! }.not_to change(Waba, :count)
  end

  # workspaces.waba_id has no unique index — which is part of why this table
  # exists. First holder keeps it; a WABA never moves between tenants.
  it "leaves a duplicated WABA id with the first workspace only" do
    first = legacy_workspace(waba_id: "WABA-DUP")
    second = legacy_workspace(waba_id: "WABA-DUP")

    backfill!

    expect(Waba.where(waba_id: "WABA-DUP").pluck(:workspace_id)).to eq([ first.id ])
    expect(second.reload.wabas).to be_empty
  end

  it "leaves the WABA's business unset when another workspace owns that business" do
    other = create(:workspace)
    create(:meta_business, workspace: other, meta_business_id: "biz-shared")
    workspace = legacy_workspace(waba_id: "WABA-LEGACY", meta_business_id: "biz-shared")

    backfill!

    expect(workspace.reload.primary_waba.meta_business).to be_nil
  end
end
