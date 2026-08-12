module Admin
  # Cross-tenant workspace management. Unscoped Workspace queries are sanctioned
  # here and only here (plus webhook routing) — see CLAUDE.md.
  class WorkspacesController < BaseController
    before_action :require_super_admin!, only: :destroy

    PER_PAGE = 50

    # GET /admin/workspaces?page=1
    def index
      # phone_numbers preloaded because quality is derived from the lines now —
      # without it this page is 50 extra queries.
      scope = Workspace.includes(:phone_numbers).order(created_at: :desc)
      total = scope.count
      page = [ params[:page].to_i, 1 ].max
      workspaces = scope.limit(PER_PAGE).offset((page - 1) * PER_PAGE).to_a

      ids = workspaces.map(&:id)
      user_counts = User.where(workspace_id: ids).group(:workspace_id).count
      contact_counts = Contact.where(workspace_id: ids).group(:workspace_id).count
      campaign_counts = Campaign.where(workspace_id: ids).group(:workspace_id).count

      render json: {
        workspaces: workspaces.map { |w|
          {
            id: w.id,
            name: w.name,
            live: w.live?,
            mode: w.mode,
            quality_rating: w.derived_quality_rating,
            suspended: w.suspended?,
            users: user_counts.fetch(w.id, 0),
            contacts: contact_counts.fetch(w.id, 0),
            campaigns: campaign_counts.fetch(w.id, 0),
            created_at: w.created_at
          }
        },
        page:, per_page: PER_PAGE, total:,
        stats: stats
      }
    end

    # GET /admin/workspaces/:id
    def show
      render json: detail(workspace)
    end

    # PATCH /admin/workspaces/:id — force_mock toggle (and rename). Change +
    # audit commit together: no unaudited mutations.
    def update
      ActiveRecord::Base.transaction do
        workspace.update!(params.permit(:force_mock, :name))
        audit!("workspace.update", target: workspace,
               metadata: { changes: workspace.previous_changes.slice("force_mock", "name") })
      end
      render json: detail(workspace)
    end

    # POST /admin/workspaces/:id/suspend
    def suspend
      ActiveRecord::Base.transaction do
        workspace.suspend!
        audit!("workspace.suspend", target: workspace)
      end
      render json: detail(workspace)
    end

    # POST /admin/workspaces/:id/unsuspend
    def unsuspend
      ActiveRecord::Base.transaction do
        workspace.unsuspend!
        audit!("workspace.unsuspend", target: workspace)
      end
      render json: detail(workspace)
    end

    # DELETE /admin/workspaces/:id — audit + destroy commit together: the trail
    # captures what died (no FK to workspace, so the row survives the cascade),
    # and a failed destroy can't leave a lying audit row behind.
    def destroy
      ActiveRecord::Base.transaction do
        audit!("workspace.destroy", target: workspace,
               metadata: { id: workspace.id, name: workspace.name })
        workspace.destroy!
      end
      head :no_content
    end

    private

    def workspace
      @workspace ||= Workspace.find(params[:id])
    end

    def detail(w)
      {
        id: w.id,
        name: w.name,
        live: w.live?,
        mode: w.mode,
        force_mock: w.force_mock?,
        quality_rating: w.derived_quality_rating,
        suspended: w.suspended?,
        suspended_at: w.suspended_at,
        created_at: w.created_at,
        connection: {
          phone_number_id: w.phone_number_id,
          waba_id: w.waba_id,
          business_phone_number: w.business_phone_number,
          token_verified_at: w.token_verified_at
        },
        # One report per WABA, not per workspace: sends, webhook lag and
        # connection state are all scoped to the account Meta issued, and a
        # workspace holding two of them can have one healthy and one dead.
        health: w.wabas.map { |waba| Observability::WabaHealth.for(waba) },
        users: w.users.order(:created_at).as_json(only: %i[id name email role]),
        volume: {
          contacts: w.contacts.count,
          campaigns: w.campaigns.count,
          messages: w.messages.count
        }
      }
    end

    # Platform-wide headline numbers for the dashboard. Live-ness is derived per
    # workspace (credential resolution), so count in Ruby — fleet size is small
    # at this phase and the index already pays one full-table order anyway.
    def stats
      all = Workspace.all.to_a
      {
        workspaces: all.size,
        live: all.count(&:live?),
        suspended: all.count(&:suspended?),
        contacts: Contact.count,
        campaigns: Campaign.count
      }
    end
  end
end
