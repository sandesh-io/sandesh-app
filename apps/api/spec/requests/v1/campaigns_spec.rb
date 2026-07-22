require "rails_helper"

RSpec.describe "V1::Campaigns" do
  let!(:user) { create(:user) }
  let!(:workspace) { user.workspace }
  let!(:template) { create(:message_template, workspace:, category: "MARKETING") }

  before do
    MessageRate.find_or_create_by!(category: "MARKETING", market: "AU", effective_from: Date.new(2026, 1, 1)) { |r| r.price_micros = 61_600 }
  end

  describe "POST /v1/campaigns/estimate" do
    it "returns audience size and cost without persisting" do
      3.times { |i| create(:contact, workspace:, wa_id: "6140000000#{i}", tags: %w[promo]) }

      expect {
        post "/v1/campaigns/estimate",
             params: { message_template_id: template.id, audience_tags: %w[promo] },
             headers: auth_headers(user), as: :json
      }.not_to change(Campaign, :count)

      body = response.parsed_body
      expect(body["audience_count"]).to eq(3)
      expect(body["estimated_cost_cents"]).to be > 0
      expect(body["sample"].length).to eq(3)
    end
  end

  describe "POST /v1/campaigns" do
    it "dispatches immediately with no schedule" do
      create(:contact, workspace:, tags: %w[promo])
      expect {
        post "/v1/campaigns", params: { name: "Now", message_template_id: template.id, audience_tags: %w[promo], variable_values: [ "", "10%" ] },
             headers: auth_headers(user), as: :json
      }.to have_enqueued_job(CampaignDispatchJob)
      expect(response.parsed_body["status"]).to eq("draft")
    end

    it "schedules for the future instead of dispatching" do
      create(:contact, workspace:, tags: %w[promo])
      expect {
        post "/v1/campaigns",
             params: { name: "Later", message_template_id: template.id, audience_tags: %w[promo], variable_values: [ "", "10%" ], scheduled_at: 2.hours.from_now.iso8601 },
             headers: auth_headers(user), as: :json
      }.not_to have_enqueued_job(CampaignDispatchJob)
      expect(response.parsed_body["status"]).to eq("scheduled")
    end

    it "refuses a template blocked by the platform (regression)" do
      template.block!("Prohibited product")
      create(:contact, workspace:, tags: %w[promo])

      expect {
        post "/v1/campaigns", params: { name: "x", message_template_id: template.id, audience_tags: %w[promo], variable_values: [ "", "10%" ] },
             headers: auth_headers(user), as: :json
      }.not_to change(Campaign, :count)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("This template has been blocked by the platform.")
    end

    it "refuses an empty audience" do
      post "/v1/campaigns", params: { name: "x", message_template_id: template.id, audience_tags: %w[nobody] },
           headers: auth_headers(user), as: :json
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "refuses a half-connected workspace instead of silently mock-blasting" do
      workspace.update!(access_token: "tok-but-no-number")
      create(:contact, workspace:, tags: %w[promo])

      post "/v1/campaigns", params: { name: "x", message_template_id: template.id, audience_tags: %w[promo], variable_values: [ "", "10%" ] },
           headers: auth_headers(user), as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/incomplete/)
    end

    it "allows the same workspace once pinned to demo mode" do
      workspace.update!(access_token: "tok-but-no-number", force_mock: true)
      create(:contact, workspace:, tags: %w[promo])

      post "/v1/campaigns", params: { name: "x", message_template_id: template.id, audience_tags: %w[promo], variable_values: [ "", "10%" ] },
           headers: auth_headers(user), as: :json

      expect(response).to have_http_status(:created)
    end
  end

  describe "lifecycle actions" do
    let(:campaign) { create(:campaign, workspace:, message_template: template, status: "sending", total_count: 5, sent_count: 2) }

    it "pauses and resumes, re-queueing only the unsent audience" do
      sent_to = create(:contact, workspace:, tags: %w[promo])
      create(:message, workspace:, campaign:, contact: sent_to, direction: "outbound")
      create(:contact, workspace:, tags: %w[promo]) # unsent
      campaign.update!(audience_tags: %w[promo])

      post "/v1/campaigns/#{campaign.id}/pause", headers: auth_headers(user)
      expect(campaign.reload.status).to eq("paused")

      expect {
        post "/v1/campaigns/#{campaign.id}/resume", headers: auth_headers(user)
      }.to have_enqueued_job(CampaignSendJob).exactly(1).times # only the unsent contact
      expect(campaign.reload.status).to eq("sending")
    end

    # Regression: total_count is the finish line CampaignSendJob checks. The audience
    # can shrink while paused (opt-outs, deletions) — a stale pre-pause total strands
    # the campaign in "sending" forever.
    it "recomputes total_count on resume as already-messaged + remaining audience" do
      already = create(:contact, workspace:, tags: %w[promo])
      create(:message, workspace:, campaign:, contact: already, direction: "outbound")
      2.times { create(:contact, workspace:, tags: %w[promo]) }
      campaign.update!(status: "paused", audience_tags: %w[promo], total_count: 9) # stale finish line

      expect {
        post "/v1/campaigns/#{campaign.id}/resume", headers: auth_headers(user)
      }.to have_enqueued_job(CampaignSendJob).exactly(2).times

      expect(campaign.reload).to have_attributes(status: "sending", total_count: 3)
    end

    it "completes immediately when the remaining audience shrank to zero" do
      already = create(:contact, workspace:, tags: %w[promo])
      create(:message, workspace:, campaign:, contact: already, direction: "outbound")
      campaign.update!(status: "paused", audience_tags: %w[promo])
      already.opt_out!(source: "agent") # nobody left to send to

      expect {
        post "/v1/campaigns/#{campaign.id}/resume", headers: auth_headers(user)
      }.not_to have_enqueued_job(CampaignSendJob)

      expect(campaign.reload).to have_attributes(status: "completed", total_count: 1)
      expect(campaign.completed_at).to be_present
    end

    # Regression: without this check resume flips to "sending", every job no-ops
    # on the blocked template, and the campaign silently freezes.
    it "422s a resume once the template was blocked by the platform" do
      create(:contact, workspace:, tags: %w[promo])
      campaign.update!(status: "paused", audience_tags: %w[promo])
      template.block!("Prohibited product")

      expect {
        post "/v1/campaigns/#{campaign.id}/resume", headers: auth_headers(user)
      }.not_to have_enqueued_job(CampaignSendJob)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("This template has been blocked by the platform.")
      expect(campaign.reload.status).to eq("paused")
    end

    it "422s a resume on a campaign that is not paused" do
      campaign.update!(status: "sending")

      expect {
        post "/v1/campaigns/#{campaign.id}/resume", headers: auth_headers(user)
      }.not_to have_enqueued_job(CampaignSendJob)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to match(/paused/)
    end

    it "cancels a sending campaign" do
      post "/v1/campaigns/#{campaign.id}/cancel", headers: auth_headers(user)
      expect(campaign.reload.status).to eq("canceled")
    end

    it "duplicates as a fresh draft" do
      campaign.update!(name: "Original", audience_tags: %w[promo])
      expect {
        post "/v1/campaigns/#{campaign.id}/duplicate", headers: auth_headers(user)
      }.to change(Campaign, :count).by(1)
      copy = Campaign.order(:created_at).last
      expect(copy).to have_attributes(name: "Original (copy)", status: "draft", audience_tags: %w[promo])
      expect(copy.sent_count).to eq(0)
    end
  end
end
