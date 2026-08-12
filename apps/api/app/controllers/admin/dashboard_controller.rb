module Admin
  # Platform overview for the operator console: headline stats, an onboarding
  # time series (workspaces + users created per day), and the newest tenants.
  class DashboardController < BaseController
    SERIES_DAYS = 30
    RECENT_LIMIT = 6

    # GET /admin/dashboard
    def show
      workspaces = Workspace.order(created_at: :desc).to_a

      render json: {
        stats: stats(workspaces),
        onboarding: onboarding_series,
        onboarding_capacity: capacity_window,
        unhealthy_wabas: unhealthy_wabas,
        recent_workspaces: recent_rows(workspaces.first(RECENT_LIMIT))
      }
    end

    private

    # The first operational question in production is "which tenant is
    # broken". Only the accounts with something to say are returned — a list
    # that includes healthy tenants is a list nobody reads.
    def unhealthy_wabas
      Observability::WabaHealth.fleet.reject { |report| report[:healthy] }
    end

    # Meta's rolling onboarding cap, which is an app-level budget shared by
    # every tenant — so the operator is the only person who can see it whole,
    # and the only person who can act on it (ask Meta to raise it).
    def capacity_window
      window = Onboarding::Capacity.window
      {
        used: window.used,
        limit: window.limit,
        remaining: window.remaining,
        window_days: window.window_days,
        at_cap: window.at_cap?,
        frees_at: window.frees_at
      }
    end

    # Live-ness is derived per workspace (credential resolution), so count in
    # Ruby — same trade-off as Admin::WorkspacesController#stats.
    def stats(workspaces)
      {
        workspaces: workspaces.size,
        live: workspaces.count(&:live?),
        suspended: workspaces.count(&:suspended?),
        users: User.count,
        contacts: Contact.count,
        campaigns: Campaign.count,
        messages: Message.count,
        pending_templates: MessageTemplate.where(status: "pending").count
      }
    end

    # One point per calendar day (UTC) for the last SERIES_DAYS days, zero-filled
    # so the chart never has gaps.
    def onboarding_series
      from = (SERIES_DAYS - 1).days.ago.beginning_of_day
      workspace_counts = Workspace.where(created_at: from..).group("date(created_at)").count
      user_counts = User.where(created_at: from..).group("date(created_at)").count

      (0...SERIES_DAYS).map do |offset|
        date = from.to_date + offset
        {
          date: date.iso8601,
          workspaces: workspace_counts.fetch(date, 0),
          users: user_counts.fetch(date, 0)
        }
      end
    end

    def recent_rows(workspaces)
      ids = workspaces.map(&:id)
      contact_counts = Contact.where(workspace_id: ids).group(:workspace_id).count
      campaign_counts = Campaign.where(workspace_id: ids).group(:workspace_id).count

      workspaces.map do |w|
        {
          id: w.id,
          name: w.name,
          live: w.live?,
          suspended: w.suspended?,
          contacts: contact_counts.fetch(w.id, 0),
          campaigns: campaign_counts.fetch(w.id, 0),
          created_at: w.created_at
        }
      end
    end
  end
end
