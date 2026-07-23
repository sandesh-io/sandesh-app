module Admin
  # Cross-tenant user management. Unscoped User queries are sanctioned here and
  # only here — see CLAUDE.md. Block, don't delete: no destroy on purpose.
  class UsersController < BaseController
    PER_PAGE = 50

    # GET /admin/users?page=1&workspace_id=&q=
    def index
      scope = User.includes(:workspace).order(created_at: :desc)
      scope = scope.where(workspace_id: params[:workspace_id]) if params[:workspace_id].present?
      if params[:q].present?
        scope = scope.where("email ILIKE :q OR name ILIKE :q",
                            q: "%#{ActiveRecord::Base.sanitize_sql_like(params[:q])}%")
      end

      total = scope.count
      page = [ params[:page].to_i, 1 ].max
      users = scope.limit(PER_PAGE).offset((page - 1) * PER_PAGE)

      render json: {
        users: users.map { |u| row(u) },
        page:, per_page: PER_PAGE, total:
      }
    end

    # GET /admin/users/:id
    def show
      render json: detail(user)
    end

    # PATCH /admin/users/:id — role change (owner|member), last-owner guarded.
    # The workspace lock serializes this against every other owner-invariant
    # mutation (admin disable, tenant demote/remove/leave) and makes the audit
    # row atomic with the change.
    def update
      new_role = params[:role].to_s
      unless User::ROLES.include?(new_role)
        return render json: { error: "Unknown role." }, status: :unprocessable_entity
      end

      user.workspace.with_lock do
        if new_role != "owner" && last_enabled_owner?(user)
          return render json: { error: "This workspace must keep at least one enabled owner." },
                        status: :unprocessable_entity
        end

        user.update!(role: new_role)
        if user.previous_changes.key?("role")
          audit!("user.update", target: user, metadata: { changes: user.previous_changes.slice("role") })
        end
      end
      render json: detail(user)
    end

    # POST /admin/users/:id/disable
    def disable
      user.workspace.with_lock do
        if last_enabled_owner?(user)
          return render json: { error: "This workspace must keep at least one enabled owner." },
                        status: :unprocessable_entity
        end

        user.disable!
        audit!("user.disable", target: user, metadata: { email: user.email })
      end
      render json: detail(user)
    end

    # POST /admin/users/:id/enable
    def enable
      ActiveRecord::Base.transaction do
        user.enable!
        audit!("user.enable", target: user, metadata: { email: user.email })
      end
      render json: detail(user)
    end

    private

    def user
      @user ||= User.find(params[:id])
    end

    # The invariant every mutation here protects: a workspace is never left with
    # zero enabled owners (nobody could manage the team or the connection again).
    def last_enabled_owner?(u)
      u.owner? && !u.disabled? &&
        u.workspace.users.where(role: "owner", disabled_at: nil).where.not(id: u.id).none?
    end

    def row(u)
      {
        id: u.id,
        name: u.name,
        email: u.email,
        role: u.role,
        disabled: u.disabled?,
        workspace: { id: u.workspace.id, name: u.workspace.name },
        created_at: u.created_at
      }
    end

    def detail(u)
      row(u).merge(disabled_at: u.disabled_at)
    end
  end
end
