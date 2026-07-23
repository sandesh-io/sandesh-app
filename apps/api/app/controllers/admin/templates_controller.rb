module Admin
  # Cross-tenant template oversight: read + policy block/unblock only. Unscoped
  # MessageTemplate queries are sanctioned here and only here — see CLAUDE.md.
  # No create/edit/delete and no Meta re-submit: `status` belongs to Meta;
  # blocked_at is the operator's own column.
  class TemplatesController < BaseController
    PER_PAGE = 50

    # GET /admin/templates?page=1&workspace_id=&status=&category=&q=
    def index
      scope = MessageTemplate.includes(:workspace).order(created_at: :desc)
      scope = scope.where(workspace_id: params[:workspace_id]) if params[:workspace_id].present?
      scope = scope.where(status: params[:status]) if params[:status].present?
      scope = scope.where(category: params[:category]) if params[:category].present?
      if params[:q].present?
        scope = scope.where("name ILIKE :q", q: "%#{ActiveRecord::Base.sanitize_sql_like(params[:q])}%")
      end

      total = scope.count
      page = [ params[:page].to_i, 1 ].max
      templates = scope.limit(PER_PAGE).offset((page - 1) * PER_PAGE)

      render json: {
        templates: templates.map { |t| row(t) },
        page:, per_page: PER_PAGE, total:
      }
    end

    # GET /admin/templates/:id
    def show
      render json: detail(template)
    end

    # POST /admin/templates/:id/block — policy take-down, reason required
    def block
      reason = params[:reason].to_s.strip
      if reason.empty?
        return render json: { error: "A reason is required to block a template." },
                      status: :unprocessable_entity
      end

      ActiveRecord::Base.transaction do
        template.block!(reason)
        audit!("template.block", target: template, metadata: { name: template.name, reason: })
      end
      render json: detail(template)
    end

    # POST /admin/templates/:id/unblock
    def unblock
      ActiveRecord::Base.transaction do
        template.unblock!
        audit!("template.unblock", target: template, metadata: { name: template.name })
      end
      render json: detail(template)
    end

    private

    def template
      @template ||= MessageTemplate.find(params[:id])
    end

    def row(t)
      {
        id: t.id,
        name: t.name,
        language: t.language,
        category: t.category,
        status: t.status,
        quality_rating: t.quality_rating,
        blocked: t.blocked?,
        workspace: { id: t.workspace.id, name: t.workspace.name },
        created_at: t.created_at
      }
    end

    def detail(t)
      row(t).merge(
        body: t.body,
        header_type: t.header_type,
        header_text: t.header_text,
        footer_text: t.footer_text,
        buttons: t.buttons,
        variables: t.variables,
        sample_values: t.sample_values,
        rejected_reason: t.rejected_reason,
        blocked_at: t.blocked_at,
        blocked_reason: t.blocked_reason
      )
    end
  end
end
