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

  # Cross-tenant credential bleed regression. `.env` carries ONE business's real
  # Meta token; ungated, every workspace with empty columns resolved it, reported
  # live?, and sent through the `.env` owner's number — their billing, their
  # quality rating. The fallback now belongs to a single named workspace.
  describe "environment fallback scoping" do
    let(:other) { create(:workspace) }
    let(:env_creds) { { "WHATSAPP_ACCESS_TOKEN" => "env-token", "WHATSAPP_PHONE_NUMBER_ID" => "111" } }

    it "does not resolve env credentials in production when no workspace is bound" do
      allow(Rails.env).to receive(:production?).and_return(true)
      with_env(env_creds) do
        creds = described_class.for(workspace)
        expect(creds.configured?).to be(false)
        expect(creds.access_token).to be_nil
      end
    end

    it "resolves env credentials for the bound workspace only" do
      with_env(env_creds.merge("WHATSAPP_ENV_WORKSPACE_ID" => workspace.id.to_s)) do
        expect(described_class.for(workspace)).to have_attributes(access_token: "env-token", phone_number_id: "111")
        expect(described_class.for(other)).to have_attributes(access_token: nil, phone_number_id: nil)
        expect(described_class.for(other).configured?).to be(false)
      end
    end

    it "leaves an unbound tenant's own columns fully working" do
      other.update!(access_token: "own-token", phone_number_id: "999", waba_id: "888")
      with_env(env_creds.merge("WHATSAPP_ENV_WORKSPACE_ID" => workspace.id.to_s)) do
        expect(described_class.for(other)).to have_attributes(
          access_token: "own-token", phone_number_id: "999", waba_id: "888"
        )
      end
    end

    it "keeps the app-level secret and Graph version ungated — neither is a tenant credential" do
      with_env("WHATSAPP_APP_SECRET" => "app-secret", "WHATSAPP_ENV_WORKSPACE_ID" => workspace.id.to_s) do
        expect(described_class.for(other).app_secret).to eq("app-secret")
        expect(described_class.for(other).graph_version).to eq("v25.0")
      end
    end
  end

  # Meta scopes the access token to the WABA, so the asset graph — not the
  # workspace — is where a token comes from once one exists.
  describe "WABA resolution" do
    let(:workspace) { create(:workspace, :live) }
    let!(:primary) { create(:waba, workspace:, waba_id: "WABA-P", access_token: "primary-token") }

    it "prefers the primary WABA's token over the legacy workspace columns" do
      expect(described_class.for(workspace)).to have_attributes(access_token: "primary-token", waba_id: "WABA-P")
    end

    it "falls back to the legacy columns when the primary WABA carries no token" do
      primary.update!(access_token: nil)

      expect(described_class.for(workspace)).to have_attributes(access_token: "EAAG-test-token", waba_id: "WABA-P")
    end

    it "falls back entirely for a workspace that has no WABA row yet" do
      primary.destroy!

      expect(described_class.for(workspace)).to have_attributes(access_token: "EAAG-test-token", waba_id: "20000000001")
    end

    it "resolves the primary WABA for a line that names none of its own" do
      line = workspace.default_phone_number

      expect(described_class.for(workspace, phone_number: line).access_token).to eq("primary-token")
    end

    describe "a second WABA" do
      let!(:second) { create(:waba, workspace:, primary: false, waba_id: "WABA-S", access_token: "second-token") }
      let(:line) { create(:phone_number, workspace:, waba: second, meta_phone_number_id: "PN-SECOND") }

      it "sends on its own token and its own WABA id" do
        expect(described_class.for(workspace, phone_number: line)).to have_attributes(
          access_token: "second-token", waba_id: "WABA-S", phone_number_id: "PN-SECOND"
        )
      end

      # The whole point of the asset graph. Falling back here would send on the
      # first WABA's account, under its quality rating, on its bill.
      it "never borrows the primary WABA's token when its own is missing" do
        second.update!(access_token: nil)

        creds = described_class.for(workspace, phone_number: line)
        expect(creds.access_token).to be_nil
        expect(creds.configured?).to be(false)
      end

      it "never borrows the environment's token either" do
        second.update!(access_token: nil)

        with_env("WHATSAPP_ACCESS_TOKEN" => "env-token", "WHATSAPP_WABA_ID" => "env-waba") do
          expect(described_class.for(workspace, phone_number: line)).to have_attributes(
            access_token: nil, waba_id: "WABA-S"
          )
        end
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

    # Settings must not tell an unconnected tenant it is configured.
    it "is none for a workspace the env credentials do not belong to" do
      other = create(:workspace)
      with_env("WHATSAPP_ACCESS_TOKEN" => "env-token", "WHATSAPP_ENV_WORKSPACE_ID" => workspace.id.to_s) do
        expect(described_class.source_for(workspace)).to eq("environment")
        expect(described_class.source_for(other)).to eq("none")
      end
    end
  end
end
