class CampaignDispatchJob < ApplicationJob
  queue_as :campaigns

  def perform(campaign_id)
    Campaigns::Dispatcher.new(Campaign.find(campaign_id)).call
  end
end
