module V1
  class MessageTemplatesController < ApplicationController
    def index
      render json: current_workspace.message_templates.order(created_at: :desc)
    end

    def create
      template = current_workspace.message_templates.new(template_params.merge(status: "pending"))
      # Derive placeholder labels from the body when the client doesn't send any.
      if template.variables.blank? && template.variable_count.positive?
        template.variables = Array.new(template.variable_count) { |i| "Variable #{i + 1}" }
      end
      template.save!
      # Live mode: submit to Meta for review via the WABA templates endpoint (phase 2).
      # Mock mode: auto-approve shortly so the flow is demoable.
      MockTemplateReviewJob.set(wait: 8.seconds).perform_later(template.id) unless current_workspace.live?
      render json: template, status: :created
    end

    private

    def template_params
      params.permit(:name, :language, :category, :body, variables: [])
    end
  end
end
