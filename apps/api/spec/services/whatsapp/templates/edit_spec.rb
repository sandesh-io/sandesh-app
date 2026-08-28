require "rails_helper"

RSpec.describe Whatsapp::Templates::Edit do
  let(:workspace) { create(:workspace, :live, waba_id: "WABA1", access_token: "tok") }
  let(:template) { create(:message_template, workspace:, status: "pending", meta_template_id: "meta-123") }
  let(:endpoint) { "https://graph.facebook.com/v25.0/meta-123" }

  it "edits at the template id, not the WABA, and leaves the row pending for re-review" do
    stub = stub_request(:post, endpoint)
      .with(headers: { "Authorization" => "Bearer tok" })
      .to_return(status: 200, body: { success: true }.to_json)

    template.update!(rejected_reason: "was rejected once")
    described_class.call(template)

    expect(stub).to have_been_requested
    expect(template.reload).to have_attributes(status: "pending", rejected_reason: nil, meta_template_id: "meta-123")
  end

  it "never sends name or language — Meta fixes both at creation" do
    stub_request(:post, endpoint).to_return(status: 200, body: "{}")

    described_class.call(template)

    expect(WebMock).to have_requested(:post, endpoint).with { |req|
      body = JSON.parse(req.body)
      !body.key?("name") && !body.key?("language") && body["components"].present?
    }
  end

  it "records a 4xx as a rejection with Meta's reason — terminal, no raise" do
    stub_request(:post, endpoint)
      .to_return(status: 400, body: { error: { message: "Invalid parameter" } }.to_json)

    described_class.call(template)

    expect(template.reload).to have_attributes(status: "rejected", rejected_reason: "Invalid parameter")
  end

  it "raises retryable on 5xx so the job backs off" do
    stub_request(:post, endpoint).to_return(status: 500, body: "{}")

    expect { described_class.call(template) }.to raise_error(described_class::RetryableError)
  end

  it "refuses a template Meta has never seen rather than posting to a blank id" do
    orphan = create(:message_template, workspace:, status: "pending", meta_template_id: nil)

    described_class.call(orphan)

    expect(orphan.reload.status).to eq("rejected")
    expect(orphan.rejected_reason).to match(/never submitted to Meta/)
  end
end
