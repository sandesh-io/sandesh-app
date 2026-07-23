require "rails_helper"

RSpec.describe Campaigns::Dispatcher do
  include ActiveJob::TestHelper

  let(:workspace) { create(:workspace) }
  let(:template) { create(:message_template, workspace:) }
  let(:campaign) { create(:campaign, workspace:, message_template: template, audience_tag: "vip") }

  it "enqueues one send job per opted-in contact in the audience" do
    create_list(:contact, 2, workspace:, tags: [ "vip" ])
    create(:contact, workspace:, tags: [ "vip" ], opt_in_status: "opted_out") # excluded
    create(:contact, workspace:, tags: [ "other" ])                           # excluded

    expect { described_class.new(campaign).call }
      .to have_enqueued_job(CampaignSendJob).exactly(2).times

    expect(campaign.reload).to have_attributes(status: "sending", total_count: 2)
  end

  it "completes immediately when the audience is empty" do
    described_class.new(campaign).call
    expect(campaign.reload.status).to eq("completed")
  end

  it "does not double-dispatch a campaign that already left draft" do
    campaign.update!(status: "sending")
    expect { described_class.new(campaign).call }.not_to have_enqueued_job(CampaignSendJob)
  end

  # A scheduled campaign dispatches long after creation — the operator may have
  # blocked the template in between.
  it "refuses to fan out a template blocked by the platform (regression)" do
    create(:contact, workspace:, tags: [ "vip" ])
    template.block!("Prohibited product")

    expect { described_class.new(campaign).call }.not_to have_enqueued_job(CampaignSendJob)
    expect(campaign.reload.status).to eq("draft") # untouched, visibly not sent
  end
end
