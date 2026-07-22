require "rails_helper"

RSpec.describe Whatsapp::Credentials do
  let(:workspace) { create(:workspace) }

  describe ".for" do
    it "is unconfigured when neither workspace nor env has credentials" do
      creds = described_class.for(workspace)
      expect(creds.configured?).to be(false)
      expect(creds.access_token).to be_nil
    end

    it "resolves from env when the workspace has no credentials" do
      with_env("WHATSAPP_ACCESS_TOKEN" => "env-token", "WHATSAPP_PHONE_NUMBER_ID" => "111", "WHATSAPP_WABA_ID" => "222") do
        creds = described_class.for(workspace)
        expect(creds).to have_attributes(access_token: "env-token", phone_number_id: "111", waba_id: "222")
        expect(creds.configured?).to be(true)
      end
    end

    it "prefers workspace columns over env" do
      workspace.update!(access_token: "ws-token", phone_number_id: "999")
      with_env("WHATSAPP_ACCESS_TOKEN" => "env-token", "WHATSAPP_PHONE_NUMBER_ID" => "111") do
        creds = described_class.for(workspace)
        expect(creds).to have_attributes(access_token: "ws-token", phone_number_id: "999")
      end
    end

    it "still reads the legacy WHATSAPP_TOKEN name" do
      with_env("WHATSAPP_TOKEN" => "legacy-token") do
        expect(described_class.for(workspace).access_token).to eq("legacy-token")
      end
    end

    it "is not configured with a token but no phone number id" do
      with_env("WHATSAPP_ACCESS_TOKEN" => "env-token") do
        expect(described_class.for(workspace).configured?).to be(false)
      end
    end
  end

  describe ".source_for" do
    it "is none / environment / workspace in that order of specificity" do
      expect(described_class.source_for(workspace)).to eq("none")
      with_env("WHATSAPP_ACCESS_TOKEN" => "env-token") do
        expect(described_class.source_for(workspace)).to eq("environment")
        workspace.update!(access_token: "ws-token")
        expect(described_class.source_for(workspace)).to eq("workspace")
      end
    end
  end
end
