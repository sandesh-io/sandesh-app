require "rails_helper"

RSpec.describe "V1::Messages" do
  let(:user) { create(:user) }
  let(:workspace) { user.workspace }
  let(:contact) { create(:contact, workspace:) }
  let(:inbound) do
    create(:message, workspace:, contact:, direction: "inbound", status: "delivered",
                     body: "Do you ship to Perth?", wa_message_id: "wamid.customer.1")
  end

  describe "POST /v1/messages/:id/reaction" do
    it "reacts to a customer message" do
      post "/v1/messages/#{inbound.id}/reaction", params: { emoji: "❤️" },
           headers: auth_headers(user), as: :json

      expect(response).to have_http_status(:created)
      expect(response.parsed_body["reactions"])
        .to contain_exactly(hash_including("emoji" => "❤️", "actor" => "agent", "by" => user.name))
    end

    it "replaces the business reaction rather than stacking a second one" do
      post "/v1/messages/#{inbound.id}/reaction", params: { emoji: "👍" }, headers: auth_headers(user), as: :json
      post "/v1/messages/#{inbound.id}/reaction", params: { emoji: "😂" }, headers: auth_headers(user), as: :json

      expect(inbound.reactions.by_agent.count).to eq(1)
      expect(inbound.reactions.by_agent.sole.emoji).to eq("😂")
    end

    it "keeps the customer's reaction alongside the business one" do
      MessageReaction.set!(message: inbound, actor: "contact", emoji: "🙏")

      post "/v1/messages/#{inbound.id}/reaction", params: { emoji: "👍" }, headers: auth_headers(user), as: :json

      expect(inbound.reactions.pluck(:actor, :emoji)).to contain_exactly(%w[contact 🙏], %w[agent 👍])
    end

    # Meta only supports reacting to messages the customer sent us.
    it "refuses to react to our own outbound message" do
      outbound = create(:message, workspace:, contact:, direction: "outbound")

      post "/v1/messages/#{outbound.id}/reaction", params: { emoji: "👍" }, headers: auth_headers(user), as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/customer sent/)
      expect(outbound.reactions).to be_empty
    end

    # Error 131009: Meta will not deliver a reaction to a target older than 30 days.
    it "refuses a target older than 30 days" do
      old = create(:message, workspace:, contact:, direction: "inbound", created_at: 31.days.ago)

      post "/v1/messages/#{old.id}/reaction", params: { emoji: "👍" }, headers: auth_headers(user), as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/30 days/)
    end

    it "refuses a message belonging to another workspace" do
      stranger = create(:message, direction: "inbound")

      post "/v1/messages/#{stranger.id}/reaction", params: { emoji: "👍" }, headers: auth_headers(user), as: :json

      expect(response).to have_http_status(:not_found)
      expect(stranger.reactions).to be_empty
    end

    it "rejects an empty emoji" do
      post "/v1/messages/#{inbound.id}/reaction", params: { emoji: " " }, headers: auth_headers(user), as: :json

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe "DELETE /v1/messages/:id/reaction" do
    it "clears the business reaction and leaves the customer's" do
      MessageReaction.set!(message: inbound, actor: "agent", emoji: "👍", user:)
      MessageReaction.set!(message: inbound, actor: "contact", emoji: "🙏")

      delete "/v1/messages/#{inbound.id}/reaction", headers: auth_headers(user)

      expect(response).to have_http_status(:ok)
      expect(inbound.reactions.pluck(:actor)).to eq([ "contact" ])
    end

    it "is a no-op when there is nothing to clear" do
      delete "/v1/messages/#{inbound.id}/reaction", headers: auth_headers(user)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["reactions"]).to eq([])
    end
  end

  describe "GET /v1/conversations/:id" do
    it "serialises reactions in the thread" do
      convo = workspace.conversations.create!(contact:)
      MessageReaction.set!(message: inbound, actor: "contact", emoji: "😮")
      plain = create(:message, workspace:, contact:, body: "On its way")

      get "/v1/conversations/#{convo.id}", headers: auth_headers(user)

      messages = response.parsed_body["messages"]
      expect(messages.find { |m| m["id"] == inbound.id }["reactions"].sole)
        .to include("emoji" => "😮", "actor" => "contact", "by" => contact.name)
      expect(messages.find { |m| m["id"] == plain.id }["reactions"]).to eq([])
    end
  end
end
