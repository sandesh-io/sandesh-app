module Admin
  # The deletion / deauthorization backlog, cross-tenant by design.
  #
  # It exists because the linkage is not guaranteed: the deauthorize and data
  # deletion callbacks name a Meta user id that may never match anything Sandesh
  # stores (docs/TECH_PROVIDER.md, G11). Automatic resolution handles what it
  # can; everything else lands here, where an operator can attach the right
  # workspace by hand and answer the request. A deletion request nobody can
  # answer is an App Review problem, so "unresolvable" has to be a state someone
  # reaches deliberately rather than a queue nobody can see.
  class MetaRequestsController < BaseController
    PER_PAGE = 50

    # GET /admin/meta_requests?page=1&kind=&status=&linked=unlinked&q=
    def index
      scope = MetaUserRequest.includes(:workspace).recent_first
      scope = scope.where(kind: params[:kind]) if params[:kind].present?
      scope = scope.where(status: params[:status]) if params[:status].present?
      scope = scope.where(workspace_id: nil) if params[:linked] == "unlinked"
      scope = scope.where.not(workspace_id: nil) if params[:linked] == "linked"
      if params[:q].present?
        term = params[:q].to_s.strip
        scope = scope.where("meta_user_id = :term OR confirmation_code = :term", term:)
      end

      total = scope.count
      page = [ params[:page].to_i, 1 ].max
      requests = scope.limit(PER_PAGE).offset((page - 1) * PER_PAGE)

      render json: {
        meta_requests: requests.map { |r| row(r) },
        page:, per_page: PER_PAGE, total:,
        # What the console badges: the queue that needs a human.
        pending_unlinked: MetaUserRequest.unlinked.count
      }
    end

    # GET /admin/meta_requests/:id
    def show
      render json: row(record).merge(payload: record.payload)
    end

    # PATCH /admin/meta_requests/:id — attach a workspace, close the request, or
    # both. The manual half of the linkage: an operator who identified the
    # customer from the Meta payload records that finding here.
    def update
      record.workspace = resolve_workspace if params.key?(:workspace_id)

      if params[:status].present?
        return render json: { error: "Unknown status." }, status: :unprocessable_entity unless MetaUserRequest::STATUSES.include?(params[:status])

        record.status = params[:status]
        # Completion is a claim about the world — when it happened is part of the
        # answer we may have to produce for Meta.
        record.completed_at = params[:status] == "completed" ? Time.current : nil
      end

      record.save!
      audit!("meta_request.update", target: record,
                                    metadata: { workspace_id: record.workspace_id, status: record.status })
      render json: row(record)
    end

    private

    def record
      @record ||= MetaUserRequest.find(params[:id])
    end

    # Explicit null clears the link; anything else has to name a real workspace,
    # because a dangling id here would read as "answered" without being anyone's.
    def resolve_workspace
      id = params[:workspace_id]
      return nil if id.blank?

      Workspace.find(id)
    end

    def row(request)
      {
        id: request.id,
        kind: request.kind,
        status: request.status,
        meta_user_id: request.meta_user_id,
        confirmation_code: request.confirmation_code,
        workspace: request.workspace && { id: request.workspace.id, name: request.workspace.name },
        created_at: request.created_at,
        completed_at: request.completed_at
      }
    end
  end
end
