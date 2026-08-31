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

  # Meta rejects a template whose URL button carries a variable but no example,
  # before a human reviewer ever sees it. The example has to be a whole URL with
  # the suffix filled in, not the bare suffix.
  describe "dynamic URL buttons" do
    it "ships an example URL built from the link's sample value" do
      template = create(:message_template, workspace:,
        sample_values: [ "Asha", "20%", "4821" ],
        variables: [ "Customer name", "Discount", "Track order suffix" ],
        buttons: [ { "type" => "url", "text" => "Track order", "url" => "https://example.com/track/{{1}}" } ])

      buttons = described_class.build(template)[:components].find { |c| c[:type] == "BUTTONS" }[:buttons]
      expect(buttons).to eq([
        { type: "URL", text: "Track order", url: "https://example.com/track/{{1}}",
          example: [ "https://example.com/track/4821" ] }
      ])
    end

    # The link slot sits after the body's in the same values array. Sizing the
    # BODY example by variable_count would send three examples for two body
    # placeholders and Meta 400s the submission.
    it "sizes the body example by the body's own placeholders" do
      template = create(:message_template, workspace:,
        sample_values: [ "Asha", "20%", "4821" ],
        buttons: [ { "type" => "url", "text" => "Track", "url" => "https://example.com/track/{{1}}" } ])

      body = described_class.build(template)[:components].find { |c| c[:type] == "BODY" }
      expect(body[:example]).to eq(body_text: [ [ "Asha", "20%" ] ])
    end

    it "omits the body component's example when only the link takes a variable" do
      template = create(:message_template, workspace:, body: "Your order shipped. Reply STOP to opt out.",
        sample_values: [ "4821" ],
        buttons: [ { "type" => "url", "text" => "Track", "url" => "https://example.com/track/{{1}}" } ])

      components = described_class.build(template)[:components]
      expect(components.find { |c| c[:type] == "BODY" }).not_to have_key(:example)
      expect(components.find { |c| c[:type] == "BUTTONS" }[:buttons].first[:example])
        .to eq([ "https://example.com/track/4821" ])
    end

    # A label like "Track order suffix" is a fine body example and a broken URL,
    # so the link example falls back to a neutral token instead.
    it "falls back to a placeholder suffix rather than the variable label" do
      template = create(:message_template, workspace:, sample_values: [ "Asha", "20%" ],
        variables: [ "Customer name", "Discount", "Track order suffix" ],
        buttons: [ { "type" => "url", "text" => "Track", "url" => "https://example.com/track/{{1}}" } ])

      buttons = described_class.build(template)[:components].find { |c| c[:type] == "BUTTONS" }[:buttons]
      expect(buttons.first[:example]).to eq([ "https://example.com/track/sample" ])
    end

    it "leaves a static link without an example" do
      template = create(:message_template, workspace:,
        buttons: [ { "type" => "url", "text" => "Shop", "url" => "https://example.com/sale" } ])

      buttons = described_class.build(template)[:components].find { |c| c[:type] == "BUTTONS" }[:buttons]
      expect(buttons.first).not_to have_key(:example)
    end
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
