require "rails_helper"

RSpec.describe Waba do
  let(:workspace) { create(:workspace) }

  describe ".record_connection!" do
    it "creates the first WABA as primary and every later one as secondary" do
      first = described_class.record_connection!(workspace:, waba_id: "WABA-1")
      second = described_class.record_connection!(workspace:, waba_id: "WABA-2")

      expect(first.primary).to be(true)
      expect(second.primary).to be(false)
      expect(workspace.reload.primary_waba).to eq(first)
    end

    it "updates the existing row on reconnect rather than spawning a second one" do
      described_class.record_connection!(workspace:, waba_id: "WABA-1",
                                         attributes: { access_token: "old", account_review_status: "APPROVED" })

      record = described_class.record_connection!(workspace:, waba_id: "WABA-1",
                                                  attributes: { access_token: "new" })

      expect(workspace.wabas.count).to eq(1)
      expect(record.access_token).to eq("new")
      # A field Meta didn't return on this call is unknown, not empty — blanking
      # it would throw away the record of a review the customer already passed.
      expect(record.account_review_status).to eq("APPROVED")
    end

    it "clears the last failure's message, which a successful connect makes stale" do
      record = described_class.record_connection!(workspace:, waba_id: "WABA-1")
      record.update!(connection_status: "connection_lost", connection_error: "Meta cut us off")

      described_class.record_connection!(workspace:, waba_id: "WABA-1",
                                         attributes: { connection_status: "connected" })

      expect(record.reload).to have_attributes(connection_status: "connected", connection_error: nil)
    end

    # Meta's own uniqueness lives on ids we don't control, so a claim is checked,
    # never assumed. Handing this workspace the row would hand it the other
    # tenant's token.
    it "refuses a WABA id another workspace already holds" do
      other = create(:workspace)
      described_class.record_connection!(workspace: other, waba_id: "WABA-1", attributes: { access_token: "theirs" })

      expect(described_class.record_connection!(workspace:, waba_id: "WABA-1")).to be_nil
      expect(workspace.reload.wabas).to be_empty
    end

    it "returns nil for a blank WABA id rather than creating an unusable row" do
      expect(described_class.record_connection!(workspace:, waba_id: "")).to be_nil
    end
  end

  # The unique index is the backstop the model rules can't be raced past.
  it "refuses a second primary WABA on one workspace at the database level" do
    create(:waba, workspace:)

    expect { create(:waba, workspace:) }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "keeps the line when the WABA row goes, degrading it to the workspace fallback" do
    waba = create(:waba, workspace:)
    line = create(:phone_number, workspace:, waba:)

    waba.destroy!

    expect(line.reload.waba_id).to be_nil
  end

  describe MetaBusiness do
    it "records the business and links it to the WABA" do
      business = described_class.record!(workspace:, meta_business_id: "biz-42", name: "Bright Coffee Pty Ltd")
      waba = Waba.record_connection!(workspace:, waba_id: "WABA-1", business:)

      expect(business).to have_attributes(name: "Bright Coffee Pty Ltd", verification_status: "unknown")
      expect(waba.meta_business).to eq(business)
    end

    # An agency can legitimately put two workspaces behind one Business Manager.
    # The WABA is still usable without a business row; handing the second
    # workspace the first one's row would not be.
    it "refuses a business id another workspace already holds" do
      other = create(:workspace)
      described_class.record!(workspace: other, meta_business_id: "biz-42")

      expect(described_class.record!(workspace:, meta_business_id: "biz-42")).to be_nil
    end
  end
end
