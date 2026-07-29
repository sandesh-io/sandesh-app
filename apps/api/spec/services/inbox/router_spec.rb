require "rails_helper"

RSpec.describe Inbox::Router do
  let(:workspace) { create(:workspace, inbox_visibility: "private") }
  let!(:owner) { create(:user, workspace:, role: "owner") }
  let!(:member) { create(:user, workspace:, role: "member") }
  let(:contact) { create(:contact, workspace:) }

  subject(:router) { described_class.new(workspace) }

  it "keeps a contact with whoever already holds their thread" do
    workspace.conversations.create!(contact:, assigned_user: member)

    expect(router.owner_for(contact.id)).to eq(member.id)
  end

  # The whole point of the mandatory fallback: an unassigned thread on a private
  # inbox is invisible to every member, so a customer message would sit unread.
  it "never returns nil for a brand-new contact" do
    expect(router.owner_for(contact.id)).to be_present
  end

  it "routes to whoever carries the fewest unresolved threads" do
    3.times { workspace.conversations.create!(contact: create(:contact, workspace:), assigned_user: owner) }
    workspace.conversations.create!(contact: create(:contact, workspace:), assigned_user: member)

    expect(router.owner_for(contact.id)).to eq(member.id)
  end

  it "does not count resolved threads as workload" do
    3.times do
      workspace.conversations.create!(contact: create(:contact, workspace:), assigned_user: member, status: "resolved")
    end
    workspace.conversations.create!(contact: create(:contact, workspace:), assigned_user: owner)

    expect(router.owner_for(contact.id)).to eq(member.id)
  end

  it "breaks ties on user id so routing is deterministic" do
    expect(Array.new(3) { router.owner_for(create(:contact, workspace:).id) }).to all(eq([ owner.id, member.id ].min))
  end

  # A disabled account cannot log in, so routing to one is the same black hole as
  # leaving the thread unassigned.
  it "skips disabled members" do
    owner.disable!

    expect(router.owner_for(contact.id)).to eq(member.id)
  end

  it "returns nil only when nobody could log in" do
    workspace.users.find_each(&:disable!)

    expect(router.owner_for(contact.id)).to be_nil
  end

  it "ignores users in other workspaces" do
    other = create(:user)

    expect(router.owner_for(contact.id)).not_to eq(other.id)
  end
end
