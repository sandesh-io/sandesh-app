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

  # Meta refuses custom text anywhere in an AUTHENTICATION template and writes
  # the copy itself. Before this the generic builder sent the local body as a
  # BODY text component and Meta 400'd the submission — the template could
  # never be approved, whatever the business verification status.
  describe "authentication templates" do
    let(:template) { create(:message_template, :authentication, workspace:, name: "login_code") }

    it "sends Meta's fixed shape, not the customer's copy" do
      payload = described_class.build(template)

      expect(payload).to include(name: "login_code", category: "AUTHENTICATION")
      expect(payload[:components]).to eq([
        { type: "BODY", add_security_recommendation: true },
        { type: "FOOTER", code_expiration_minutes: 10 },
        { type: "BUTTONS", buttons: [ { type: "OTP", otp_type: "COPY_CODE", text: "Copy code" } ] }
      ])
    end

    it "sets a send TTL so a late passcode is dropped rather than delivered" do
      expect(described_class.build(template)[:message_send_ttl_seconds]).to eq(600)
    end

    it "never leaks local header, footer or button copy into the payload" do
      template.update!(header_type: "text", header_text: "Ignore me", footer_text: "Ignore me too",
                       buttons: [ { "type" => "url", "text" => "Open", "url" => "https://example.com" } ])

      json = described_class.build(template).to_json
      expect(json).not_to include("Ignore me", "example.com")
    end
  end
end
