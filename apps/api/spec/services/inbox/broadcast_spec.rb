require "rails_helper"

RSpec.describe Inbox::Broadcast do
  let(:workspace) { create(:workspace) }
  let!(:owner) { create(:user, workspace:, role: "owner") }
  let(:member) { create(:user, workspace:, role: "member") }
  let(:contact) { create(:contact, workspace:) }
  let(:line) { workspace.default_phone_number }
  # Eager: creating a conversation broadcasts on its own (after_create_commit),
  # and a lazy `let` would fire that inside the expectation block being counted.
  let!(:conversation) { workspace.conversations.create!(contact:, phone_number: line) }

  def workspace_stream = described_class.workspace_stream(workspace.id)
  def owners_stream    = described_class.owners_stream(workspace.id)
  def user_stream(u)   = described_class.user_stream(u.id)

  describe "targeting on a shared inbox" do
    it "sends one broadcast, to the whole workspace" do
      expect { described_class.conversation_updated(conversation) }
        .to have_broadcasted_to(workspace_stream).exactly(:once)
    end

    it "does not duplicate onto the owners stream" do
      expect { described_class.conversation_updated(conversation) }
        .not_to have_broadcasted_to(owners_stream)
    end
  end

  describe "targeting on a private inbox" do
    before { workspace.update!(inbox_visibility: "private") }

    it "never uses the workspace-wide stream" do
      conversation.update!(assigned_user_id: member.id)

      expect { described_class.conversation_updated(conversation) }
        .not_to have_broadcasted_to(workspace_stream)
    end

    it "reaches the assignee and the owners" do
      conversation.update!(assigned_user_id: member.id)

      expect { described_class.conversation_updated(conversation) }
        .to have_broadcasted_to(user_stream(member))
      expect { described_class.conversation_updated(conversation) }
        .to have_broadcasted_to(owners_stream)
    end

    # The member's list must not learn that a thread they cannot open exists.
    it "does not reach a member the thread is not assigned to" do
      other = create(:user, workspace:, role: "member")
      conversation.update!(assigned_user_id: member.id)

      expect { described_class.conversation_updated(conversation) }
        .not_to have_broadcasted_to(user_stream(other))
    end

    it "reaches owners alone when the thread is unassigned" do
      conversation.update!(assigned_user_id: nil)

      expect { described_class.conversation_updated(conversation) }
        .to have_broadcasted_to(owners_stream)
      expect { described_class.conversation_updated(conversation) }
        .not_to have_broadcasted_to(user_stream(member))
    end

    it "also notifies the member a thread was reassigned away from" do
      conversation.update!(assigned_user_id: member.id)
      other = create(:user, workspace:, role: "member")
      conversation.update!(assigned_user_id: other.id)

      expect { described_class.conversation_updated(conversation, also_notify: member.id) }
        .to have_broadcasted_to(user_stream(member))
    end
  end

  describe "payload" do
    it "carries identifiers and nothing readable" do
      message = create(:message, workspace:, contact:, phone_number: line,
                                 direction: "inbound", body: "my bank pin is 4321")
      convo = workspace.conversations.find_by!(contact:, phone_number: line)

      expect { described_class.message_created(message, convo) }
        .to have_broadcasted_to(workspace_stream)
        .with { |data|
          expect(data["event"]).to eq("message.created")
          expect(data["conversation_id"]).to eq(convo.id)
          expect(data["message_id"]).to eq(message.id)
          expect(data.to_json).not_to include("bank pin")
        }
    end

    # Postgres refuses a NOTIFY payload over 8000 bytes and the adapter
    # interpolates it straight into the statement, so a fat event does not
    # truncate — it raises inside the webhook job.
    it "stays far under the 8000-byte NOTIFY ceiling even with a huge message" do
      message = create(:message, workspace:, contact:, phone_number: line,
                                 direction: "inbound", body: "ありがとう" * 900)
      convo = workspace.conversations.find_by!(contact:, phone_number: line)

      expect { described_class.message_created(message, convo) }
        .to have_broadcasted_to(workspace_stream)
        .with { |data| expect(data.to_json.bytesize).to be < 500 }
    end
  end

  describe "failure isolation" do
    it "never lets a broadcast failure escape into the caller" do
      allow(ActionCable.server).to receive(:broadcast).and_raise(PG::Error, "payload string too long")

      expect { described_class.conversation_updated(conversation) }.not_to raise_error
    end
  end
end
