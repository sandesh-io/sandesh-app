require "rails_helper"

RSpec.describe Whatsapp::Templates::Submit do
  let(:workspace) { create(:workspace, :live, waba_id: "WABA1", access_token: "tok") }
  let(:template) { create(:message_template, workspace:, status: "pending") }
  let(:endpoint) { "https://graph.facebook.com/v25.0/WABA1/message_templates" }

  it "stores the returned meta id and stays pending for async review" do
    stub_request(:post, endpoint)
      .with(headers: { "Authorization" => "Bearer tok" })
      .to_return(status: 200, body: { id: "meta-123", status: "PENDING", category: "MARKETING" }.to_json)

    described_class.call(template)

    expect(template.reload).to have_attributes(meta_template_id: "meta-123", status: "pending", rejected_reason: nil)
  end

  it "marks a 4xx refusal rejected with Meta's reason — terminal, no raise" do
    stub_request(:post, endpoint)
      .to_return(status: 400, body: { error: { message: "Template name already exists" } }.to_json)

    described_class.call(template)

    expect(template.reload).to have_attributes(status: "rejected", rejected_reason: "Template name already exists")
  end

  it "raises retryable on 5xx so the job retries" do
    stub_request(:post, endpoint).to_return(status: 500, body: "{}")

    expect { described_class.call(template) }.to raise_error(described_class::RetryableError)
    expect(template.reload.status).to eq("pending")
  end

  it "raises retryable on network timeout" do
    stub_request(:post, endpoint).to_timeout
    expect { described_class.call(template) }.to raise_error(described_class::RetryableError)
  end

  it "fails fast without a WABA ID" do
    workspace.update!(waba_id: nil)
    described_class.call(template)
    expect(template.reload.status).to eq("rejected")
    expect(template.rejected_reason).to match(/WABA ID/)
  end

  it "declines media-header templates honestly instead of a cryptic Meta 400" do
    template.update!(header_type: "image")
    described_class.call(template)
    expect(template.reload.rejected_reason).to match(/Sync from Meta/)
  end
end
