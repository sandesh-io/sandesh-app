module V1
  # Command-center summary for the dashboard.
  class SummariesController < ApplicationController
    def show
      ws = current_workspace
      outbound = ws.messages.outbound

      render json: {
        # headline volume
        contacts: ws.contacts.count,
        opted_in: ws.contacts.opted_in.count,
        open_windows: ws.contacts.where(last_inbound_at: Contact::CSW_DURATION.ago..).count,
        campaigns: ws.campaigns.count,
        sent: outbound.count,
        delivered: outbound.where(status: %w[delivered read]).count,
        read: outbound.where(status: "read").count,
        failed: outbound.where(status: "failed").count,
        replies: ws.messages.inbound.count,
        auto_replies: outbound.where(automated: true).count,
        approved_templates: ws.message_templates.approved.count,
        spend_cents: ws.campaigns.sum(:estimated_cost_cents),

        # inbox snapshot — the daily-work surface. Follows the same visibility gate
        # as /v1/conversations: without it a private inbox would still put every
        # teammate's customer names and message snippets on this dashboard.
        inbox: {
          open: visible_conversations.where(status: %w[open pending snoozed]).count,
          unassigned: visible_conversations.unassigned.where.not(status: "resolved").count,
          resolved_today: visible_conversations.where(status: "resolved", resolved_at: Time.current.beginning_of_day..).count
        },

        # Up to 5 actionable threads. On a shared inbox that means unowned work;
        # on a private one nobody but the owner ever sees an unassigned thread, so
        # the useful list is the member's own unresolved threads.
        needs_attention: needs_attention(ws),
        # The list means two different things — say which, rather than making the
        # dashboard re-derive it and risk labelling a member's own threads
        # "needs an owner".
        needs_attention_kind: own_view?(ws) ? "yours" : "unowned",

        # 7-day outbound activity for the trend chart (oldest → newest)
        daily_activity: daily_activity(ws),

        quality_rating: ws.derived_quality_rating, # worst registered line, same source as the connection card
        mode: ws.live? ? "live" : "mock", # derived — the stored column can lag until the next save
        recent_campaigns: ws.campaigns.order(created_at: :desc).limit(5).map do |c|
          c.as_json(only: %i[id name status created_at]).merge(counts: c.counts)
        end
      }
    end

    private

    # A member on a private inbox never sees an unassigned thread, so "unowned
    # work" is an empty list for them by construction.
    def own_view?(ws)
      ws.private_inbox? && !current_user.owner?
    end

    def needs_attention(ws)
      scope = visible_conversations.where.not(status: "resolved")
      scope = scope.unassigned unless own_view?(ws)
      scope.by_activity.includes(:contact).limit(5).map do |c|
        last = c.contact.messages.order(:created_at).last
        { id: c.id, contact_id: c.contact_id, name: c.contact.name, snippet: last&.body, at: last&.created_at, unread: c.unread_count }
      end
    end

    def daily_activity(ws)
      counts = ws.messages.outbound
                 .where(created_at: 6.days.ago.beginning_of_day..)
                 .group("DATE(created_at)").count
      (0..6).map do |i|
        date = (6 - i).days.ago.to_date
        { date: date.iso8601, label: date.strftime("%a"), count: counts[date] || 0 }
      end
    end
  end
end
