# Mock mode: stands in for Meta's template review (real review: minutes–24h).
class MockTemplateReviewJob < ApplicationJob
  queue_as :default

  def perform(template_id)
    template = MessageTemplate.find_by(id: template_id)
    template&.update!(status: "approved") if template&.status == "pending"
  end
end
