require "rails_helper"

RSpec.describe PhoneNumber do
  let(:workspace) { create(:workspace) }

  describe "validations" do
    it "accepts only the known purposes" do
      line = build(:phone_number, workspace:, purpose: "billboard")

      expect(line).not_to be_valid
      expect(line.errors[:purpose]).to be_present
    end

    it "requires an assignee for a personal line — an unowned one is a black hole" do
      line = build(:phone_number, workspace:, purpose: "personal")

      expect(line).not_to be_valid
      expect(line.errors[:assigned_user]).to include("is required for a personal line")

      line.assigned_user = create(:user, workspace:, role: "member")
      expect(line).to be_valid
    end

    it "rejects an assignee from another workspace" do
      line = build(:phone_number, workspace:, purpose: "personal", assigned_user: create(:user))

      expect(line).not_to be_valid
      expect(line.errors[:assigned_user]).to include("must belong to this workspace")
    end
  end

  # Go-live safety: windows earned on the old (often simulated) number have no
  # counterpart at Meta — honouring one would 131047 on the first free-form send.
  describe "re-pointing at a different Meta number" do
    it "clears that line's conversation windows — and only that line's" do
      line = create(:phone_number, workspace:)
      moved = workspace.conversations.create!(
        contact: create(:contact, workspace:), phone_number: line, last_inbound_at: 1.hour.ago
      )
      untouched = workspace.conversations.create!(
        contact: create(:contact, workspace:), last_inbound_at: 1.hour.ago
      )

      line.update!(meta_phone_number_id: "PN-REAL")

      expect(moved.reload.last_inbound_at).to be_nil
      expect(untouched.reload.window_open?).to be(true)
    end

    it "leaves windows alone when only display fields change" do
      line = create(:phone_number, workspace:)
      convo = workspace.conversations.create!(
        contact: create(:contact, workspace:), phone_number: line, last_inbound_at: 1.hour.ago
      )

      line.update!(display_name: "Support AU", display_phone_number: "+61 400 222 333")

      expect(convo.reload.window_open?).to be(true)
    end
  end

  describe "deletion" do
    it "refuses to destroy the default line directly — it mirrors the workspace connection" do
      default = workspace.default_phone_number

      expect(default.destroy).to be(false)
      expect(default.errors[:base].sole).to match(/default line/)
      expect(default.reload).to be_persisted
    end

    it "still lets workspace teardown remove every line (destroyed_by_association)" do
      workspace_id = workspace.id
      create(:phone_number, workspace:)

      expect { workspace.destroy! }
        .to change { PhoneNumber.where(workspace_id:).count }.from(2).to(0)
    end
  end

  describe "invariants from review" do
    it "requires a Meta id on every non-default line — no silent sends through the default number" do
      line = workspace.phone_numbers.build(meta_phone_number_id: nil)

      expect(line).not_to be_valid
      expect(line.errors[:meta_phone_number_id]).to be_present
    end

    it "clears the assignee when a personal line is demoted, handing routing back to the router" do
      member = create(:user, workspace:, role: "member")
      line = create(:phone_number, workspace:, purpose: "personal", assigned_user: member)

      line.update!(purpose: "shared")

      expect(line.reload.assigned_user_id).to be_nil
    end

    it "demotes a member's personal lines to shared when the member is deleted" do
      member = create(:user, workspace:, role: "member")
      line = create(:phone_number, workspace:, purpose: "personal", assigned_user: member)

      member.destroy!

      expect(line.reload).to have_attributes(purpose: "shared", assigned_user_id: nil)
    end
  end
end
