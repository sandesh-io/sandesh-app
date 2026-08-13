module V1
  class MessageTemplatesController < ApplicationController
    def index
      templates = current_workspace.message_templates.order(created_at: :desc)
      templates = templates.where(status: params[:status]) if params[:status].present?
      templates = templates.where(category: params[:category]) if params[:category].present?
      if params[:q].present?
        q = "%#{params[:q].downcase}%"
        templates = templates.where("LOWER(name) LIKE :q OR LOWER(body) LIKE :q", q:)
      end
      render json: templates
    end

    def create
      template = current_workspace.message_templates.new(template_params.merge(status: "pending"))
      # Derive placeholder labels from the body when the client doesn't send any.
      if template.variables.blank? && template.variable_count.positive?
        template.variables = Array.new(template.variable_count) { |i| "Variable #{i + 1}" }
      end
      template.save!
      submit_for_review(template)
      render json: template, status: :created
    end

    # POST /v1/message_templates/:id/duplicate — clone as an editable draft.
    def duplicate
      source = current_workspace.message_templates.find(params[:id])
      copy = current_workspace.message_templates.new(source.attributes.except("id", "created_at", "updated_at", "meta_template_id", "rejected_reason"))
      copy.name = unique_name("#{source.name}_copy")
      copy.status = "draft"
      copy.quality_rating = "UNKNOWN"
      copy.save!
      render json: copy, status: :created
    end

    # POST /v1/message_templates/:id/resubmit — re-send a rejected/draft template.
    def resubmit
      template = current_workspace.message_templates.find(params[:id])
      unless %w[rejected draft].include?(template.status)
        return render json: { error: "Only rejected or draft templates can be resubmitted." }, status: :unprocessable_entity
      end

      template.update!(template_params.merge(status: "pending", rejected_reason: nil))
      submit_for_review(template)
      render json: template
    end

    # POST /v1/message_templates/sync — mirror the WABA's templates from Meta,
    # so templates created in WhatsApp Manager become sendable here.
    # Deliberately still a WORKSPACE question, unlike the per-line gates on
    # registration, verification and business profile. Templates hang off a WABA,
    # and Whatsapp::Templates::Import only ever reads the WABA that
    # `workspace.credentials` resolves — the primary one. Gating this per line
    # would let a live second-WABA line unlock a sync that then ran on the dead
    # primary token and failed anyway. Per-WABA template sync is its own job (see
    # roadmap 9i residual), and the same reasoning keeps Connections::Verify
    # workspace-level.
    def sync
      unless current_workspace.live?
        return render json: { error: "Connect your WhatsApp credentials first — there is nothing to sync in mock mode." }, status: :unprocessable_entity
      end

      result = Whatsapp::Templates::Import.call(current_workspace)
      if result.ok
        render json: { created: result.created, updated: result.updated, skipped: result.skipped }
      else
        render json: { error: result.error }, status: :bad_gateway
      end
    end

    # GET /v1/message_templates/library — curated starter templates by use-case.
    # One-click "Use this" prefills the builder (big onboarding/selling feature).
    def library
      render json: Templates::LIBRARY
    end

    private

    def template_params
      params.permit(
        :name, :language, :category, :body, :header_type, :header_text, :footer_text,
        variables: [], sample_values: [], buttons: [ %i[type text url phone] ]
      )
    end

    # Workspace-level for the same reason as #sync: a template is submitted to a
    # WABA, and TemplateSubmitJob submits to the resolved (primary) one.
    def submit_for_review(template)
      if current_workspace.live?
        TemplateSubmitJob.perform_later(template.id)
      else
        # Mock mode: auto-approve shortly so the flow is demoable.
        MockTemplateReviewJob.set(wait: 8.seconds).perform_later(template.id)
      end
    end

    def unique_name(base)
      name = base
      i = 2
      while current_workspace.message_templates.exists?(name:, language: params[:language] || "en")
        name = "#{base}_#{i}"
        i += 1
      end
      name
    end
  end
end
