module Admin
  # Operator attention feed, derived on read — no notification rows to keep in
  # sync. Three sources: templates awaiting review (always shown, however old),
  # plus workspace signups and user joins inside the lookback window.
  class NotificationsController < BaseController
    LIMIT = 30
    LOOKBACK = 14.days

    # GET /admin/notifications
    def index
      since = LOOKBACK.ago
      items = pending_templates + new_workspaces(since) + new_users(since)

      render json: {
        notifications: items.sort_by { |i| i[:at] }.reverse.first(LIMIT),
        pending_templates: items.count { |i| i[:kind] == "template_pending" }
      }
    end

    private

    def pending_templates
      MessageTemplate.includes(:workspace).where(status: "pending").map do |t|
        {
          kind: "template_pending",
          at: t.created_at,
          template: { id: t.id, name: t.name, category: t.category },
          workspace: { id: t.workspace_id, name: t.workspace.name }
        }
      end
    end

    def new_workspaces(since)
      Workspace.where(created_at: since..).map do |w|
        {
          kind: "workspace_created",
          at: w.created_at,
          workspace: { id: w.id, name: w.name }
        }
      end
    end

    def new_users(since)
      User.includes(:workspace).where(created_at: since..).map do |u|
        {
          kind: "user_joined",
          at: u.created_at,
          user: { id: u.id, name: u.name, email: u.email },
          workspace: { id: u.workspace_id, name: u.workspace.name }
        }
      end
    end
  end
end
