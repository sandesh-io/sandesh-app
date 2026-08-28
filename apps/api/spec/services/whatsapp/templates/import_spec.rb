require "rails_helper"

RSpec.describe Whatsapp::Templates::Import do
  let(:workspace) { create(:workspace, :live, waba_id: "WABA1", access_token: "tok") }
  let(:endpoint) { %r{graph\.facebook\.com/v25\.0/WABA1/message_templates} }

  def remote_template(overrides = {})
    {
      "id" => "meta-1", "name" => "spring_sale", "status" => "APPROVED",
      "category" => "MARKETING", "language" => "en",
      "quality_score" => { "score" => "GREEN" },
      "components" => [
        { "type" => "BODY", "text" => "Hi {{1}}, sale on! Reply STOP to opt out." },
        { "type" => "FOOTER", "text" => "Sandesh HQ" },
        { "type" => "BUTTONS", "buttons" => [ { "type" => "URL", "text" => "Shop", "url" => "https://x.co" } ] }
      ]
    }.merge(overrides)
  end

  def stub_list(*templates)
    stub_request(:get, endpoint).to_return(status: 200, body: { data: templates }.to_json)
  end

  it "creates local mirrors of remote templates" do
    stub_list(remote_template)

    result = described_class.call(workspace)

    expect(result.ok).to be(true)
    expect(result.created).to eq(1)
    template = workspace.message_templates.find_by!(name: "spring_sale")
    expect(template).to have_attributes(
      status: "approved", meta_template_id: "meta-1", quality_rating: "GREEN",
      footer_text: "Sandesh HQ", language: "en"
    )
    expect(template.body).to include("{{1}}")
    expect(template.buttons.sole).to include("type" => "url", "url" => "https://x.co")
    expect(template.variables.length).to eq(1) # labels derived for the campaign builder
  end

  it "updates an existing template in place — idempotent on (name, language)" do
    existing = create(:message_template, workspace:, name: "spring_sale", language: "en", status: "pending")
    stub_list(remote_template)

    expect { described_class.call(workspace) }.not_to change(workspace.message_templates, :count)
    expect(existing.reload.status).to eq("approved")

    # second run: nothing changed → nothing counted
    result = described_class.call(workspace)
    expect(result.created).to eq(0)
    expect(result.updated).to eq(0)
  end

  it "reports (not silently drops) a remote template that fails local validation" do
    stub_list(remote_template("name" => "bare_promo",
      "components" => [ { "type" => "BODY", "text" => "Huge sale this week only!" } ]))

    result = described_class.call(workspace)

    expect(result.skipped.sole).to match(/bare_promo/)
    expect(workspace.message_templates.exists?(name: "bare_promo")).to be(false)
  end

  # Regression: the rejected template used to be initialized through
  # workspace.message_templates, which left it in the association's in-memory
  # target. The association's autosave then re-raised it on the next save of the
  # workspace — "Message templates is invalid", thrown from wherever that save
  # happened to be. In production that was Whatsapp::BusinessProfile, and it took
  # ConnectionSyncJob down mid-run.
  it "leaves the workspace saveable after a remote template fails validation" do
    stub_list(remote_template("name" => "bare_promo",
      "components" => [ { "type" => "BODY", "text" => "Huge sale this week only!" } ]))

    described_class.call(workspace)

    expect { workspace.update!(meta_business_profile: { "about" => "hi" }) }.not_to raise_error
  end

  it "follows pagination" do
    page2 = "https://graph.facebook.com/v25.0/WABA1/message_templates?after=cursor"
    stub_request(:get, endpoint)
      .to_return(status: 200, body: { data: [ remote_template ], paging: { next: page2 } }.to_json)
      .then.to_return(status: 200, body: { data: [ remote_template("id" => "meta-2", "name" => "second_one") ] }.to_json)

    result = described_class.call(workspace)
    expect(result.created).to eq(2)
  end

  it "surfaces a Meta API error" do
    stub_request(:get, endpoint).to_return(status: 401, body: { error: { message: "Session has expired" } }.to_json)

    result = described_class.call(workspace)
    expect(result.ok).to be(false)
    expect(result.error).to eq("Session has expired")
  end
end
