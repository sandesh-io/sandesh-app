require "rails_helper"

RSpec.describe Whatsapp::Templates::Destroy do
  let(:workspace) { create(:workspace, :live, waba_id: "WABA1", access_token: "tok") }
  let(:template) { create(:message_template, workspace:, name: "spring_sale", status: "rejected", meta_template_id: "meta-123") }
  let(:endpoint) { "https://graph.facebook.com/v25.0/WABA1/message_templates" }

  it "deletes by hsm_id, never by name alone — name-only wipes every language" do
    stub = stub_request(:delete, endpoint)
      .with(query: { hsm_id: "meta-123", name: "spring_sale" }, headers: { "Authorization" => "Bearer tok" })
      .to_return(status: 200, body: { success: true }.to_json)

    expect(described_class.call(template).ok).to be(true)
    expect(stub).to have_been_requested
  end

  it "skips Meta entirely for a template that never got there" do
    draft = create(:message_template, workspace:, status: "draft", meta_template_id: nil)

    expect(described_class.call(draft).ok).to be(true)
    expect(WebMock).not_to have_requested(:delete, endpoint)
  end

  it "treats a 404 as success — Meta has already let the name go" do
    stub_request(:delete, endpoint).with(query: hash_including({})).to_return(status: 404, body: "{}")

    expect(described_class.call(template).ok).to be(true)
  end

  it "fails with Meta's reason on a 4xx so the local row survives" do
    stub_request(:delete, endpoint).with(query: hash_including({}))
      .to_return(status: 400, body: { error: { message: "Template is in use" } }.to_json)

    result = described_class.call(template)

    expect(result).to have_attributes(ok: false, error: "Template is in use")
  end

  it "fails rather than raises on a network fault" do
    stub_request(:delete, endpoint).with(query: hash_including({})).to_timeout

    result = described_class.call(template)

    expect(result.ok).to be(false)
    expect(result.error).to match(/left in place/)
  end
end
