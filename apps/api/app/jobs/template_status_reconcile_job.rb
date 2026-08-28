# Meta's verdict on a submitted template arrives as a
# `message_template_status_update` webhook — but ONLY if that field is ticked in
# the Meta app's webhook configuration, which is a dashboard setting no code
# here can enforce and which is not on by default. Unsubscribed, Meta approves
# the template and says nothing: the row sits at `pending` forever, it never
# reaches the `approved` scope, and no campaign can ever select it. The
# connection reads healthy the whole time.
#
# This sweep is the floor under that. Every workspace still waiting on a verdict
# re-reads its templates from Meta, whether or not a single webhook ever lands.
# Templates::Import is already the idempotent upsert for exactly this data, so
# the reconciliation is the same code path as the customer's "Sync from Meta"
# button — just run for them.
#
# Scoped to workspaces that are actually waiting: a WABA with nothing pending
# costs no Graph call at all. Isolated per workspace like ConnectionHealthJob —
# one tenant's dead token must not end the sweep for everyone after it.
#
# Reads the PRIMARY WABA only, because Templates::Import does (workspace-level
# credentials, same reasoning as V1::MessageTemplatesController#sync). A second
# WABA's templates still depend on the webhook.
class TemplateStatusReconcileJob < ApplicationJob
  queue_as :default

  # Meta usually reviews in minutes. Younger than this and the template is
  # normally still in review, and the webhook — when it is subscribed — beats
  # this job to the verdict anyway.
  MIN_AGE = 10.minutes

  def perform(workspace_id = nil)
    scope(workspace_id).find_each do |workspace|
      # Simulated workspaces have nothing at Meta to ask; MockTemplateReviewJob
      # already approves their templates.
      next unless workspace.live?

      Whatsapp::Templates::Import.call(workspace)
    rescue StandardError => e
      Rails.error.report(e, context: { workspace_id: workspace.id, job: "TemplateStatusReconcileJob" })
    end
  end

  private

  def scope(workspace_id)
    return Workspace.where(id: workspace_id) if workspace_id

    Workspace.where(force_mock: false, suspended_at: nil).where(id: waiting_workspace_ids)
  end

  # `meta_template_id` present means Meta accepted the submission and owes us a
  # verdict. Without it the template has not been submitted yet (or the POST
  # failed terminally, which Submit records as `rejected`), and asking Meta
  # about it would only cost a call.
  def waiting_workspace_ids
    MessageTemplate.where(status: "pending")
                   .where.not(meta_template_id: nil)
                   .where(updated_at: ..MIN_AGE.ago)
                   .select(:workspace_id)
  end
end
