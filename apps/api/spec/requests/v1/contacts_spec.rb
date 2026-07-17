require "rails_helper"

RSpec.describe "V1::Contacts" do
  let(:user) { create(:user) }
  let(:workspace) { user.workspace }

  describe "PATCH /v1/contacts/:id/opt_in" do
    let(:contact) { create(:contact, workspace:, opt_in_status: "unknown", opted_in_at: nil, opt_in_source: nil) }

    it "records consent with evidence" do
      patch "/v1/contacts/#{contact.id}/opt_in", params: { source: "phone call 2026-07-16" }, headers: auth_headers(user)
      expect(response).to have_http_status(:ok)
      expect(contact.reload).to have_attributes(opt_in_status: "opted_in", opt_in_source: "phone call 2026-07-16")
    end

    it "refuses consent without a source" do
      patch "/v1/contacts/#{contact.id}/opt_in", params: { source: " " }, headers: auth_headers(user)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(contact.reload.opt_in_status).to eq("unknown")
    end
  end

  describe "POST /v1/contacts/import" do
    let(:csv) { "name,wa_id,tags\nLiam,61411000201,sydney;lead\nMia,61411000202,\nBad,abc,\n" }

    it "imports valid rows, reports skipped ones, records consent source" do
      post "/v1/contacts/import", params: { csv:, consent: true, opt_in_source: "AU list Jul 2026" }, headers: auth_headers(user)

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["created"]).to eq(2)
      expect(body["skipped"].length).to eq(1)
      expect(workspace.contacts.find_by(wa_id: "61411000201")).to have_attributes(
        opt_in_status: "opted_in", opt_in_source: "AU list Jul 2026", tags: %w[sydney lead]
      )
    end

    it "refuses import without the consent attestation" do
      expect {
        post "/v1/contacts/import", params: { csv:, consent: false }, headers: auth_headers(user)
      }.not_to change(Contact, :count)
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "skips duplicates within the workspace" do
      create(:contact, workspace:, wa_id: "61411000201")
      post "/v1/contacts/import", params: { csv:, consent: true }, headers: auth_headers(user)
      expect(response.parsed_body["created"]).to eq(1)
    end
  end
end
