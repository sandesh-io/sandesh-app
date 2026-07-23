# Live mode: submits a template to Meta for review. Terminal refusals (4xx) are
# recorded on the template by the service; only network/5xx failures retry.
class TemplateSubmitJob < ApplicationJob
  queue_as :default
  retry_on Whatsapp::Templates::Submit::RetryableError, wait: :polynomially_longer, attempts: 5

  def perform(template_id)
    template = MessageTemplate.find_by(id: template_id)
    return unless template&.status == "pending" # deleted or already reviewed

    Whatsapp::Templates::Submit.call(template)
  end
end
