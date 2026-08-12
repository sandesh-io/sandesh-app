require "rails_helper"

RSpec.describe InboxChannel do
  let(:workspace) { create(:workspace) }
  let(:owner) { create(:user, workspace:, role: "owner") }
  let(:member) { create(:user, workspace:, role: "member") }

  def subscribe_as(user)
    stub_connection current_user: user, current_workspace: user.workspace
    subscribe
  end

  it "streams the workspace and the subscriber's own stream" do
    subscribe_as(member)

    expect(subscription).to be_confirmed
    expect(subscription).to have_stream_from(Inbox::Broadcast.workspace_stream(workspace.id))
    expect(subscription).to have_stream_from(Inbox::Broadcast.user_stream(member.id))
  end

  it "adds the owners stream for an owner" do
    subscribe_as(owner)

    expect(subscription).to have_stream_from(Inbox::Broadcast.owners_stream(workspace.id))
  end

  it "does not give a member the owners stream" do
    subscribe_as(member)

    expect(subscription).not_to have_stream_from(Inbox::Broadcast.owners_stream(workspace.id))
  end

  # Tenancy: the stream names come from the connection's identity, never from
  # anything the browser sends, so there is no parameter to point at another
  # workspace.
  it "never streams another workspace" do
    other = create(:workspace)
    subscribe_as(owner)

    expect(subscription).not_to have_stream_from(Inbox::Broadcast.workspace_stream(other.id))
    expect(subscription).not_to have_stream_from(Inbox::Broadcast.owners_stream(other.id))
  end

  it "ignores a workspace_id the client tries to pass" do
    other = create(:workspace)
    stub_connection current_user: member, current_workspace: workspace
    subscribe(workspace_id: other.id)

    expect(subscription).to have_stream_from(Inbox::Broadcast.workspace_stream(workspace.id))
    expect(subscription).not_to have_stream_from(Inbox::Broadcast.workspace_stream(other.id))
  end
end
