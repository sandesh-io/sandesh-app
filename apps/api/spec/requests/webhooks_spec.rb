require "rails_helper"

RSpec.describe "Meta webhooks" do
  describe "GET /webhooks/whatsapp (verify handshake)" do
    it "echoes the challenge for the right token" do
      get "/webhooks/whatsapp",
          params: { "hub.mode" => "subscribe", "hub.verify_token" => "sandesh-dev", "hub.challenge" => "abc123" }
      expect(response).to have_http_status(:ok)
      expect(response.body).to eq("abc123")
    end

    it "rejects a wrong token" do
      get "/webhooks/whatsapp", params: { "hub.mode" => "subscribe", "hub.verify_token" => "wrong" }
      expect(response).to have_http_status(:forbidden)
    end
  end

  describe "POST /webhooks/whatsapp" do
    let!(:workspace) { create(:workspace) }
    let!(:contact) { create(:contact, workspace:, wa_id: "614555000111") }

    let(:payload) do
      { entry: [ { changes: [ { value: { messages: [ { id: "wamid.X", from: "614555000111", text: { body: "STOP" } } ] } } ] } ] }
    end

    it "stores the event once, processes inbound + honours STOP" do
      expect {
        post "/webhooks/whatsapp", params: payload.to_json, headers: { "CONTENT_TYPE" => "application/json" }
      }.to change(WebhookEvent, :count).by(1)
      expect(response).to have_http_status(:ok)

      perform_enqueued_jobs
      expect(contact.reload.opt_in_status).to eq("opted_out")
      expect(contact.messages.inbound.sole.body).to eq("STOP")

      # duplicate delivery → no new event
      expect {
        post "/webhooks/whatsapp", params: payload.to_json, headers: { "CONTENT_TYPE" => "application/json" }
      }.not_to change(WebhookEvent, :count)
    end
  end
end
