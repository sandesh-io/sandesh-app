require "rails_helper"

RSpec.describe Workspace do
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
end
