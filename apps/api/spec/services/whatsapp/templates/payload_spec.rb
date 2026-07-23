require "rails_helper"

RSpec.describe Whatsapp::Templates::Payload do
  let(:workspace) { create(:workspace) }

  it "builds name/language/category and a BODY component with examples for {{n}}" do
    template = create(:message_template, workspace:, name: "spring_sale",
                                         sample_values: [ "Asha", "20%" ])

    payload = described_class.build(template)

    expect(payload).to include(name: "spring_sale", language: "en", category: "MARKETING")
    body = payload[:components].find { |c| c[:type] == "BODY" }
    expect(body[:text]).to include("{{1}}")
    expect(body[:example]).to eq(body_text: [ [ "Asha", "20%" ] ])
  end

  it "falls back to variable labels, then generic samples" do
    template = create(:message_template, workspace:, sample_values: [], variables: [ "Customer name", "" ])

    body = described_class.build(template)[:components].find { |c| c[:type] == "BODY" }
    expect(body[:example]).to eq(body_text: [ [ "Customer name", "Sample 2" ] ])
  end

  it "includes header, footer and mapped buttons" do
    template = create(:message_template, workspace:,
      header_type: "text", header_text: "Big news",
      footer_text: "Reply STOP to opt out",
      buttons: [
        { "type" => "quick_reply", "text" => "Stop" },
        { "type" => "url", "text" => "Shop", "url" => "https://example.com" },
        { "type" => "phone", "text" => "Call us", "phone" => "+61480001234" }
      ])

    components = described_class.build(template)[:components]
    types = components.map { |c| c[:type] }
    expect(types).to eq(%w[HEADER BODY FOOTER BUTTONS])
    expect(components.last[:buttons]).to eq([
      { type: "QUICK_REPLY", text: "Stop" },
      { type: "URL", text: "Shop", url: "https://example.com" },
      { type: "PHONE_NUMBER", text: "Call us", phone_number: "+61480001234" }
    ])
  end

  it "omits example blocks when the template has no variables" do
    template = create(:message_template, workspace:, body: "Static text. Reply STOP to opt out.")
    body = described_class.build(template)[:components].find { |c| c[:type] == "BODY" }
    expect(body).not_to have_key(:example)
  end
end
