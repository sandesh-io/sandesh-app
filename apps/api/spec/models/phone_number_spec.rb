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

  # Meta scopes the access token to the WABA, so whether a send is real is a
  # property of the line, not of the workspace. Workspace#live? only ever answers
  # for the primary WABA's credentials.
  describe "#live?" do
    it "is false for a workspace with no credentials anywhere — the demo case" do
      expect(workspace.default_phone_number).not_to be_live
    end

    it "is true for the default line of a live workspace" do
      expect(create(:workspace, :live).default_phone_number).to be_live
    end

    it "is true for a second-WABA line holding its own token while the workspace resolves nothing" do
      live = create(:workspace, :live)
      primary = create(:waba, workspace: live, access_token: "primary-token")
      second = create(:waba, workspace: live, primary: false, access_token: "second-token")
      line = create(:phone_number, workspace: live, waba: second)

      primary.update!(access_token: nil)
      live.update!(access_token: nil)

      expect(live.reload).not_to be_live # the workspace-level answer disagrees, and that was the bug
      expect(line).to be_live
    end

    # Only ever MORE willing to send for real than the old workspace gate: a line
    # whose own token is missing inside a live workspace goes to the real client
    # and fails visibly, rather than silently simulating a delivery.
    it "keeps the workspace answer when the line's own credentials don't resolve" do
      live = create(:workspace, :live)
      second = create(:waba, workspace: live, primary: false, access_token: nil)

      expect(create(:phone_number, workspace: live, waba: second)).to be_live
    end

    it "is false whenever the workspace is pinned to force_mock" do
      live = create(:workspace, :live, force_mock: true)
      second = create(:waba, workspace: live, primary: false, access_token: "second-token")

      expect(create(:phone_number, workspace: live, waba: second)).not_to be_live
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

  describe "retirement" do
    it "keeps the row, its threads and its messages — removal is not deletion" do
      line = create(:phone_number, workspace:)
      contact = create(:contact, workspace:)
      convo = workspace.conversations.create!(contact:, phone_number: line)
      message = workspace.messages.create!(contact:, phone_number: line, direction: "outbound", body: "Hi", status: "sent")

      expect(line.deactivate!).to be(true)

      expect(line.reload).to be_deactivated
      expect(line).not_to be_sendable
      expect(convo.reload).to be_persisted
      expect(message.reload).to be_persisted
    end

    it "refuses the default line — it mirrors the workspace connection" do
      default = workspace.default_phone_number

      expect(default.deactivate!).to be(false)
      expect(default.reload).not_to be_deactivated
    end

    it "is idempotent" do
      line = create(:phone_number, workspace:)
      line.deactivate!
      first = line.reload.deactivated_at

      expect(line.deactivate!).to be(true)
      expect(line.reload.deactivated_at).to eq(first)
    end

    it "frees the campaign slot so a replacement line can take it" do
      retired = create(:phone_number, workspace:, purpose: "campaign")

      retired.deactivate!

      expect(retired.reload.purpose).to eq("shared")
      expect(create(:phone_number, workspace:, purpose: "campaign")).to be_persisted
    end

    it "drops out of the active scope but stays in the workspace's list" do
      line = create(:phone_number, workspace:)

      line.deactivate!

      expect(workspace.phone_numbers.active).not_to include(line)
      expect(workspace.phone_numbers).to include(line)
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
