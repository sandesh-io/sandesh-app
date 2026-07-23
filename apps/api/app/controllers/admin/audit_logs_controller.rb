module Admin
  # Read-only view of the append-only operator audit trail (settings page).
  class AuditLogsController < BaseController
    PER_PAGE = 50

    # GET /admin/audit_logs?page=1
    def index
      scope = AdminAuditLog.includes(:admin_user).order(created_at: :desc)
      total = scope.count
      page = [ params[:page].to_i, 1 ].max
      logs = scope.limit(PER_PAGE).offset((page - 1) * PER_PAGE)

      render json: {
        audit_logs: logs.map { |l|
          {
            id: l.id,
            action: l.action,
            admin: { name: l.admin_user.name, email: l.admin_user.email },
            target_type: l.target_type,
            target_id: l.target_id,
            metadata: l.metadata,
            ip: l.ip,
            created_at: l.created_at
          }
        },
        page:, per_page: PER_PAGE, total:
      }
    end
  end
end
