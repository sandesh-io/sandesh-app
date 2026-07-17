# Recurring worker: launches campaigns whose scheduled_at has arrived.
# Registered as a GoodJob cron entry (see config/initializers/good_job.rb).
class ScheduledCampaignDispatchJob < ApplicationJob
  queue_as :campaigns

  def perform
    Campaign.due.find_each do |campaign|
      Campaigns::Dispatcher.new(campaign).call
    end
  end
end
