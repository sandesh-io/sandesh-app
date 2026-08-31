require "rails_helper"

RSpec.describe "V1::Conversations" do
  let(:user) { create(:user) }
  let(:workspace) { user.workspace }
  let!(:template) { create(:message_template, workspace:) }

  describe "POST /v1/conversations" do
    it "opens a thread for a contact who has never messaged in" do
      contact = create(:contact, workspace:)

      expect {
        post "/v1/conversations", params: { contact_id: contact.id }, headers: auth_headers(user), as: :json
      }.to change(workspace.conversations, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(workspace.conversations.sole.contact_id).to eq(contact.id)
    end

    it "reuses the existing thread instead of duplicating it" do
      contact = create(:contact, workspace:)
      convo = workspace.conversations.create!(contact:)

      expect {
        post "/v1/conversations", params: { contact_id: contact.id }, headers: auth_headers(user), as: :json
      }.not_to change(Conversation, :count)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["id"]).to eq(convo.id)
    end

    it "404s for another tenant's contact id" do
      foreign_contact = create(:contact) # own workspace via factory

      expect {
        post "/v1/conversations", params: { contact_id: foreign_contact.id }, headers: auth_headers(user), as: :json
      }.not_to change(Conversation, :count)

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "GET /v1/conversations?phone_number_id=" do
    it "narrows the list AND the counts to that line, and rows carry the line chip" do
      other_line = create(:phone_number, workspace:, display_name: "Support AU")
      contact_a = create(:contact, workspace:)
      contact_b = create(:contact, workspace:)
      create(:message, workspace:, contact: contact_a, direction: "inbound", body: "on the default line")
      create(:message, workspace:, contact: contact_b, phone_number: other_line, direction: "inbound", body: "on the other line")

      get "/v1/conversations", params: { phone_number_id: other_line.id }, headers: auth_headers(user)

      body = response.parsed_body
      row = body["conversations"].sole
      expect(row).to include(
        "contact_id" => contact_b.id,
        "phone_number" => { "id" => other_line.id, "label" => "Support AU", "purpose" => "shared" }
      )
      # Counts follow the same line filter — they must never contradict the list.
      expect(body["counts"]).to include("all" => 1, "open" => 1)

      get "/v1/conversations", headers: auth_headers(user)
      expect(response.parsed_body["counts"]["all"]).to eq(2)
    end
  end

  describe "PATCH /v1/conversations/:id/assign" do
    let(:contact) { create(:contact, workspace:) }
    let(:convo) { workspace.conversations.create!(contact:) }

    it "assigns to me" do
      patch "/v1/conversations/#{convo.id}/assign", params: { user_id: "me" }, headers: auth_headers(user), as: :json
      expect(response).to have_http_status(:ok)
      expect(convo.reload.assigned_user_id).to eq(user.id)
    end

    it "assigns a teammate and unassigns with null" do
      teammate = create(:user, workspace:, role: "member")

      patch "/v1/conversations/#{convo.id}/assign", params: { user_id: teammate.id }, headers: auth_headers(user), as: :json
      expect(convo.reload.assigned_user_id).to eq(teammate.id)

      patch "/v1/conversations/#{convo.id}/assign", params: { user_id: nil }, headers: auth_headers(user), as: :json
      expect(response).to have_http_status(:ok)
      expect(convo.reload.assigned_user_id).to be_nil
    end

    # Regression: an unscoped user id would hand this customer conversation to
    # someone in another tenant.
    it "404s a user id from another workspace" do
      outsider = create(:user)

      patch "/v1/conversations/#{convo.id}/assign", params: { user_id: outsider.id }, headers: auth_headers(user), as: :json

      expect(response).to have_http_status(:not_found)
      expect(convo.reload.assigned_user_id).to be_nil
    end
  end

  describe "PATCH /v1/conversations/:id/read" do
    it "queues a read receipt for the latest inbound (blue ticks)" do
      contact = create(:contact, workspace:)
      convo = workspace.conversations.create!(contact:)
      create(:message, workspace:, contact:, direction: "inbound", status: "delivered", wa_message_id: "wamid.in.9")

      expect {
        patch "/v1/conversations/#{convo.id}/read", headers: auth_headers(user)
      }.to have_enqueued_job(MarkReadJob)
      expect(response).to have_http_status(:ok)
    end
  end

  describe "POST /v1/conversations/:id/send_template" do
    it "sends an approved template to an opted-in contact outside the window" do
      contact = create(:contact, workspace:, last_inbound_at: nil) # window closed
      convo = workspace.conversations.create!(contact:)

      post "/v1/conversations/#{convo.id}/send_template",
           params: { message_template_id: template.id, variable_values: [ "", "10%" ] },
           headers: auth_headers(user)

      expect(response).to have_http_status(:created)
      message = contact.messages.sole
      expect(message.body).to include(contact.name).and include("10%")
      expect(message.status).to eq("sent")
    end

    it "fills a dynamic link button's suffix per contact" do
      template.update!(buttons: [ { "type" => "url", "text" => "Track order", "url" => "https://example.com/track/{{1}}" } ])
      contact = create(:contact, workspace:)
      convo = workspace.conversations.create!(contact:)

      post "/v1/conversations/#{convo.id}/send_template",
           params: { message_template_id: template.id, variable_values: [ "", "10%", "A-8891" ] },
           headers: auth_headers(user)

      expect(response).to have_http_status(:created)
    end

    it "refuses a blank link suffix rather than send a dead-end button" do
      template.update!(buttons: [ { "type" => "url", "text" => "Track order", "url" => "https://example.com/track/{{1}}" } ])
      contact = create(:contact, workspace:)
      convo = workspace.conversations.create!(contact:)

      post "/v1/conversations/#{convo.id}/send_template",
           params: { message_template_id: template.id, variable_values: [ "", "10%" ] },
           headers: auth_headers(user)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/Track order/)
      expect(contact.messages.count).to eq(0)
    end

    it "refuses a contact without consent" do
      contact = create(:contact, workspace:, opt_in_status: "unknown")
      convo = workspace.conversations.create!(contact:)

      post "/v1/conversations/#{convo.id}/send_template",
           params: { message_template_id: template.id }, headers: auth_headers(user)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(contact.messages.count).to eq(0)
    end

    it "refuses an unapproved template" do
      template.update!(status: "pending")
      contact = create(:contact, workspace:)
      convo = workspace.conversations.create!(contact:)

      post "/v1/conversations/#{convo.id}/send_template",
           params: { message_template_id: template.id }, headers: auth_headers(user)

      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "refuses a template blocked by the platform (regression)" do
      template.block!("Prohibited product")
      contact = create(:contact, workspace:)
      convo = workspace.conversations.create!(contact:)

      post "/v1/conversations/#{convo.id}/send_template",
           params: { message_template_id: template.id }, headers: auth_headers(user)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("This template has been blocked by the platform.")
      expect(contact.messages.count).to eq(0)
    end
  end

  describe "POST /v1/conversations/:id/reply" do
    # A retired line keeps its threads readable — Meta has deregistered the
    # number, so only sending is closed, not the history.
    it "refuses to send from a retired line, with the window wide open" do
      line = create(:phone_number, workspace:)
      contact = create(:contact, workspace:)
      convo = workspace.conversations.create!(contact:, phone_number: line, last_inbound_at: 1.minute.ago)
      line.deactivate!

      expect {
        post "/v1/conversations/#{convo.id}/reply", params: { body: "hi" }, headers: auth_headers(user)
      }.not_to change(Message, :count)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/removed/)
      expect(Conversation.exists?(convo.id)).to be(true)
    end

    it "still enforces the 24h window" do
      contact = create(:contact, workspace:, last_inbound_at: 25.hours.ago)
      convo = workspace.conversations.create!(contact:)
      post "/v1/conversations/#{convo.id}/reply", params: { body: "hi" }, headers: auth_headers(user)
      expect(response).to have_http_status(:unprocessable_entity)
    end

    # Regression: mock mode has no Meta webhooks — without the simulated lifecycle
    # a demo reply would sit at "sent" forever.
    it "enqueues the mock lifecycle on a mock workspace so the reply doesn't stall at sent" do
      contact = create(:contact, workspace:, last_inbound_at: 1.hour.ago)
      convo = workspace.conversations.create!(contact:)

      expect {
        post "/v1/conversations/#{convo.id}/reply", params: { body: "On its way!" }, headers: auth_headers(user)
      }.to have_enqueued_job(MockLifecycleJob)

      expect(response).to have_http_status(:created)
      expect(contact.messages.outbound.sole.status).to eq("sent")
    end
  end
end
