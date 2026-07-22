require "rails_helper"

RSpec.describe "V1::Conversations" do
  let(:user) { create(:user) }
  let(:workspace) { user.workspace }
  let!(:template) { create(:message_template, workspace:) }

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
  end

  describe "POST /v1/conversations/:id/reply" do
    it "still enforces the 24h window" do
      contact = create(:contact, workspace:, last_inbound_at: 25.hours.ago)
      convo = workspace.conversations.create!(contact:)
      post "/v1/conversations/#{convo.id}/reply", params: { body: "hi" }, headers: auth_headers(user)
      expect(response).to have_http_status(:unprocessable_entity)
    end
  end
end
