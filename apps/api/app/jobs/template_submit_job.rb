# Live mode: gets a template in front of Meta's reviewers. Which endpoint that
# means depends on whether Meta already holds the template — creating a name it
# has seen before is refused, and editing one it has never seen has no target —
# so the branch is on meta_template_id, never on status.
#
# Terminal refusals (4xx) are recorded on the template by the service; only
# network/5xx failures retry.
class TemplateSubmitJob < ApplicationJob
  queue_as :default
  retry_on Whatsapp::Templates::Submit::RetryableError,
           Whatsapp::Templates::Edit::RetryableError,
           wait: :polynomially_longer, attempts: 5

  def perform(template_id)
    template = MessageTemplate.find_by(id: template_id)
    return unless template&.status == "pending" # deleted or already reviewed

    if template.meta_template_id.present?
      Whatsapp::Templates::Edit.call(template)
    else
      Whatsapp::Templates::Submit.call(template)
    end
  end
end
