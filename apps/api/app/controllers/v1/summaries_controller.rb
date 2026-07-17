module V1
  class SummariesController < ApplicationController
    def show
      ws = current_workspace
      outbound = ws.messages.outbound

      render json: {
        contacts: ws.contacts.count,
        opted_in: ws.contacts.opted_in.count,
        open_windows: ws.contacts.where(last_inbound_at: Contact::CSW_DURATION.ago..).count,
        campaigns: ws.campaigns.count,
        sent: outbound.count,
        delivered: outbound.where(status: %w[delivered read]).count,
        read: outbound.where(status: "read").count,
        failed: outbound.where(status: "failed").count,
        replies: ws.messages.inbound.count,
        approved_templates: ws.message_templates.approved.count,
        quality_rating: ws.quality_rating,
        mode: ws.mode,
        recent_campaigns: ws.campaigns.order(created_at: :desc).limit(5).map do |c|
          c.as_json(only: %i[id name status created_at]).merge(counts: c.counts)
        end
      }
    end
  end
end
