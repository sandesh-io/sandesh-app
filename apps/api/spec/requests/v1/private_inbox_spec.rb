require "rails_helper"

# A private inbox partitions who can SEE a thread — the workspace still has one
# WhatsApp number and one conversation row per contact. These specs pin the
# partition on every surface that can reach a conversation, including the ones
# that get there sideways (a message id, a contact id, the dashboard).
RSpec.describe "V1 private inbox" do
  let(:workspace) { create(:workspace, inbox_visibility: "private") }
  let!(:owner) { create(:user, workspace:, role: "owner") }
  let!(:alice) { create(:user, workspace:, role: "member") }
  let!(:bob) { create(:user, workspace:, role: "member") }
  let(:contact) { create(:contact, workspace:) }
  let!(:alice_thread) { workspace.conversations.create!(contact:, assigned_user: alice) }
  let!(:inbound) do
    create(:message, workspace:, contact:, direction: "inbound", status: "delivered",
                     body: "Do you ship to Perth?", wa_message_id: "wamid.customer.1")
  end

  describe "GET /v1/conversations" do
    it "shows a member only their own threads" do
      get "/v1/conversations", headers: auth_headers(bob)
      expect(response.parsed_body["conversations"]).to be_empty

      get "/v1/conversations", headers: auth_headers(alice)
      expect(response.parsed_body["conversations"].map { |c| c["id"] }).to eq([ alice_thread.id ])
    end

    it "shows the owner everything" do
      get "/v1/conversations", headers: auth_headers(owner)
      expect(response.parsed_body["conversations"].length).to eq(1)
    end

    # An "all" count that included threads the member can't open would just
    # contradict the list underneath it.
    it "scopes the filter counts to what the member can see" do
      get "/v1/conversations", headers: auth_headers(bob)
      expect(response.parsed_body["counts"]).to include("all" => 0, "open" => 0, "unassigned" => 0)

      get "/v1/conversations", headers: auth_headers(alice)
      expect(response.parsed_body["counts"]).to include("all" => 1, "mine" => 1, "unassigned" => 0)
    end
  end

  describe "reaching a teammate's thread" do
    it "404s every conversation member action" do
      get "/v1/conversations/#{alice_thread.id}", headers: auth_headers(bob)
      expect(response).to have_http_status(:not_found)

      post "/v1/conversations/#{alice_thread.id}/reply", params: { body: "hi" }, headers: auth_headers(bob), as: :json
      expect(response).to have_http_status(:not_found)

      patch "/v1/conversations/#{alice_thread.id}/status", params: { status: "resolved" }, headers: auth_headers(bob)
      expect(response).to have_http_status(:not_found)

      patch "/v1/conversations/#{alice_thread.id}/assign", params: { user_id: "me" }, headers: auth_headers(bob)
      expect(response).to have_http_status(:not_found)

      patch "/v1/conversations/#{alice_thread.id}/read", headers: auth_headers(bob)
      expect(response).to have_http_status(:not_found)

      post "/v1/conversations/#{alice_thread.id}/notes", params: { body: "peeking" }, headers: auth_headers(bob)
      expect(response).to have_http_status(:not_found)
    end

    it "leaves the thread untouched" do
      patch "/v1/conversations/#{alice_thread.id}/assign", params: { user_id: "me" }, headers: auth_headers(bob)
      expect(alice_thread.reload.assigned_user_id).to eq(alice.id)
    end

    # These reach a message by id and never touch the conversations scope. react
    # also fires a real reaction at the customer, so it is a write into someone
    # else's thread, not just a read.
    it "404s the reaction endpoints" do
      post "/v1/messages/#{inbound.id}/reaction", params: { emoji: "❤️" }, headers: auth_headers(bob), as: :json
      expect(response).to have_http_status(:not_found)

      delete "/v1/messages/#{inbound.id}/reaction", headers: auth_headers(bob)
      expect(response).to have_http_status(:not_found)

      post "/v1/messages/#{inbound.id}/reaction", params: { emoji: "❤️" }, headers: auth_headers(alice), as: :json
      expect(response).to have_http_status(:created)
    end

    # Contacts stay workspace-wide (the consent ledger is legal evidence), but the
    # chat history has to follow the inbox gate or it walks around it.
    it "hides the chat history on the contact record but keeps the consent trail" do
      get "/v1/contacts/#{contact.id}", headers: auth_headers(bob)
      expect(response.parsed_body["recent_messages"]).to be_empty
      expect(response.parsed_body["consent_events"]).not_to be_empty

      get "/v1/contacts/#{contact.id}", headers: auth_headers(alice)
      expect(response.parsed_body["recent_messages"].map { |m| m["body"] }).to include("Do you ship to Perth?")
    end

    it "refuses a contact delete that would cascade a teammate's thread" do
      delete "/v1/contacts/#{contact.id}", headers: auth_headers(bob)
      expect(response).to have_http_status(:forbidden)
      expect(Contact.exists?(contact.id)).to be(true)

      delete "/v1/contacts/#{contact.id}", headers: auth_headers(owner)
      expect(response).to have_http_status(:no_content)
    end

    it "keeps the dashboard free of teammate customer names and snippets" do
      get "/v1/summary", headers: auth_headers(bob)
      expect(response.parsed_body["inbox"]).to include("open" => 0)
      expect(response.parsed_body["needs_attention"]).to be_empty

      get "/v1/summary", headers: auth_headers(alice)
      expect(response.parsed_body["needs_attention"].map { |c| c["snippet"] }).to eq([ "Do you ship to Perth?" ])
    end

    # The list means "your open threads" to a member and "nobody owns these" to
    # the owner — the dashboard has to be told which, not guess.
    it "says which list it returned" do
      get "/v1/summary", headers: auth_headers(alice)
      expect(response.parsed_body["needs_attention_kind"]).to eq("yours")

      get "/v1/summary", headers: auth_headers(owner)
      expect(response.parsed_body["needs_attention_kind"]).to eq("unowned")
    end
  end

  describe "POST /v1/conversations" do
    it "does not hand a teammate's existing thread to the caller" do
      post "/v1/conversations", params: { contact_id: contact.id }, headers: auth_headers(bob)

      expect(response).to have_http_status(:not_found)
      expect(alice_thread.reload.assigned_user_id).to eq(alice.id)
    end

    it "claims a brand-new thread for whoever opened it" do
      fresh = create(:contact, workspace:)

      post "/v1/conversations", params: { contact_id: fresh.id }, headers: auth_headers(bob)

      expect(response).to have_http_status(:created)
      expect(workspace.conversations.find_by(contact_id: fresh.id).assigned_user_id).to eq(bob.id)
    end

    it "returns the caller's own existing thread as-is" do
      post "/v1/conversations", params: { contact_id: contact.id }, headers: auth_headers(alice)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["assigned_user_id"]).to eq(alice.id)
    end
  end

  describe "PATCH /v1/conversations/:id/assign" do
    # Unassigning is a one-way door for a member: the row drops out of their view
    # the moment it loses its owner, and they cannot take it back.
    it "refuses to let a member unassign themselves out of a thread" do
      patch "/v1/conversations/#{alice_thread.id}/assign", params: { user_id: nil },
            headers: auth_headers(alice), as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(alice_thread.reload.assigned_user_id).to eq(alice.id)
    end

    it "allows a handoff to a named teammate" do
      patch "/v1/conversations/#{alice_thread.id}/assign", params: { user_id: bob.id },
            headers: auth_headers(alice), as: :json

      expect(response).to have_http_status(:ok)
      expect(alice_thread.reload.assigned_user_id).to eq(bob.id)
    end

    # The owner sees every thread, so they can always take it back — and they need
    # this to reset a mis-routed one.
    it "still lets the owner unassign" do
      patch "/v1/conversations/#{alice_thread.id}/assign", params: { user_id: nil },
            headers: auth_headers(owner), as: :json

      expect(response).to have_http_status(:ok)
      expect(alice_thread.reload.assigned_user_id).to be_nil
    end
  end

  describe "routing an inbound message" do
    it "gives a brand-new thread an owner" do
      fresh = create(:contact, workspace:)

      create(:message, workspace:, contact: fresh, direction: "inbound", body: "Hi")

      expect(workspace.conversations.find_by(contact_id: fresh.id).assigned_user_id).to be_present
    end

    it "places a thread that was left unowned when the next message arrives" do
      alice_thread.update!(assigned_user_id: nil)

      create(:message, workspace:, contact:, direction: "inbound", body: "Still there?")

      expect(alice_thread.reload.assigned_user_id).to be_present
    end

    # Routing runs inside the message's own transaction and, for inbound, inside
    # the webhook request. Meta retries a non-200 aggressively, so a router bug
    # must never cost the message.
    it "keeps the message when the router blows up" do
      allow(Inbox::Router).to receive(:new).and_raise(StandardError, "boom")
      fresh = create(:contact, workspace:)

      message = create(:message, workspace:, contact: fresh, direction: "inbound", body: "Hi")

      expect(message).to be_persisted
      expect(workspace.conversations.find_by(contact_id: fresh.id).assigned_user_id).to be_nil
    end
  end

  describe "PATCH /v1/workspace" do
    let(:workspace) { create(:workspace) } # starts shared

    it "places every unowned thread when the owner switches it on" do
      3.times { workspace.conversations.create!(contact: create(:contact, workspace:)) }

      patch "/v1/workspace", params: { inbox_visibility: "private" }, headers: auth_headers(owner)

      expect(response.parsed_body["inbox_visibility"]).to eq("private")
      expect(workspace.conversations.unassigned.count).to eq(0)
    end

    it "is owner-only" do
      patch "/v1/workspace", params: { inbox_visibility: "private" }, headers: auth_headers(alice)

      expect(response).to have_http_status(:forbidden)
      expect(workspace.reload.inbox_visibility).to eq("shared")
    end

    it "rejects an unknown visibility" do
      patch "/v1/workspace", params: { inbox_visibility: "secret" }, headers: auth_headers(owner)

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe "a shared inbox (the default)" do
    let(:workspace) { create(:workspace) }

    it "leaves every thread visible to every member" do
      get "/v1/conversations", headers: auth_headers(bob)
      expect(response.parsed_body["conversations"].map { |c| c["id"] }).to eq([ alice_thread.id ])

      get "/v1/conversations/#{alice_thread.id}", headers: auth_headers(bob)
      expect(response).to have_http_status(:ok)
    end

    it "still allows unassigning" do
      patch "/v1/conversations/#{alice_thread.id}/assign", params: { user_id: nil },
            headers: auth_headers(bob), as: :json

      expect(response).to have_http_status(:ok)
      expect(alice_thread.reload.assigned_user_id).to be_nil
    end

    it "does not route new threads to anyone" do
      fresh = create(:contact, workspace:)

      create(:message, workspace:, contact: fresh, direction: "inbound", body: "Hi")

      expect(workspace.conversations.find_by(contact_id: fresh.id).assigned_user_id).to be_nil
    end
  end
end
