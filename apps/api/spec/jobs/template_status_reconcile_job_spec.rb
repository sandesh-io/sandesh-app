require "rails_helper"

RSpec.describe TemplateStatusReconcileJob do
  let(:workspace) { create(:workspace, :live, waba_id: "WABA1", access_token: "tok") }
  let(:endpoint) { %r{graph\.facebook\.com/v25\.0/WABA1/message_templates} }

  def stub_meta(status:, name: "login_code")
    stub_request(:get, endpoint).to_return(
      status: 200,
      headers: { "Content-Type" => "application/json" },
      body: {
        data: [ {
          id: "meta-1", name:, language: "en", status:, category: "UTILITY",
          components: [ { type: "BODY", text: "Your order {{1}} has shipped." } ]
        } ]
      }.to_json
    )
  end

  # The whole point of the job: Meta approved it and never told us, because the
  # message_template_status_update field is not ticked in the app's webhook
  # config. Without this sweep the row is stuck at `pending` forever and no
  # campaign can ever select it.
  it "picks up a verdict the status webhook never delivered" do
    template = create(:message_template, workspace:, name: "login_code", category: "UTILITY",
                                         status: "pending", meta_template_id: "meta-1",
                                         body: "Your order {{1}} has shipped.", updated_at: 1.hour.ago)
    stub_meta(status: "APPROVED")

    described_class.perform_now

    expect(template.reload.status).to eq("approved")
  end

  it "leaves a template Meta is still reviewing alone" do
    template = create(:message_template, workspace:, name: "login_code", category: "UTILITY",
                                         status: "pending", meta_template_id: "meta-1",
                                         body: "Your order {{1}} has shipped.", updated_at: 1.hour.ago)
    stub_meta(status: "PENDING")

    described_class.perform_now

    expect(template.reload.status).to eq("pending")
  end

  # One Graph call per workspace every 15 minutes is only affordable because
  # nobody who is not waiting pays it.
  it "asks Meta nothing when no template is pending" do
    create(:message_template, workspace:, status: "approved", meta_template_id: "meta-1")
    stub = stub_meta(status: "APPROVED")

    described_class.perform_now

    expect(stub).not_to have_been_requested
  end

  it "skips a template Meta has not accepted yet — no meta id, nothing to ask about" do
    create(:message_template, workspace:, status: "pending", meta_template_id: nil, updated_at: 1.hour.ago)
    stub = stub_meta(status: "APPROVED")

    described_class.perform_now

    expect(stub).not_to have_been_requested
  end

  it "waits out the review window before polling" do
    create(:message_template, workspace:, status: "pending", meta_template_id: "meta-1", updated_at: Time.current)
    stub = stub_meta(status: "APPROVED")

    described_class.perform_now

    expect(stub).not_to have_been_requested
  end

  it "skips simulated workspaces — MockTemplateReviewJob already approves those" do
    mock_workspace = create(:workspace)
    create(:message_template, workspace: mock_workspace, status: "pending",
                              meta_template_id: "meta-1", updated_at: 1.hour.ago)

    expect { described_class.perform_now }.not_to raise_error
  end

  # Same isolation rule as ConnectionHealthJob: one tenant's dead token must not
  # end the sweep for every workspace after it.
  it "reports and continues when one workspace blows up" do
    create(:message_template, workspace:, status: "pending", meta_template_id: "meta-1", updated_at: 1.hour.ago)
    allow(Whatsapp::Templates::Import).to receive(:call).and_raise(StandardError, "boom")
    expect(Rails.error).to receive(:report).with(instance_of(StandardError), any_args)

    expect { described_class.perform_now }.not_to raise_error
  end
end
