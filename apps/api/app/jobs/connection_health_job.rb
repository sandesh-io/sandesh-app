# Daily sweep: ask Meta whether every connected workspace's token still works,
# before a customer's campaign asks for us.
#
# The three existing loss signals (Cloud API 190 on send, a failed manual
# Verify, the `account_update` webhook) are all reactive — each one needs the
# customer to already be doing something, and the first two mean messages are
# failing right now. This job is the only path that can flip a workspace to
# `connection_lost` on a quiet Sunday, which is exactly when a token gets
# revoked in WhatsApp Manager.
#
# Isolated per workspace on purpose: one tenant's dead credentials, or one
# Graph call that raises, must not cost every workspace after it in the sweep.
class ConnectionHealthJob < ApplicationJob
  queue_as :default

  def perform(workspace_id = nil)
    scope(workspace_id).find_each do |workspace|
      Whatsapp::ConnectionHealth.call(workspace)
    rescue StandardError => e
      Rails.error.report(e, context: { workspace_id: workspace.id, job: "ConnectionHealthJob" })
    end
  end

  private

  # `force_mock` workspaces chose demo mode and have nothing at Meta to probe;
  # suspended ones can't log in, so a Graph call per day per suspended tenant
  # buys nothing. Everything else is filtered by Whatsapp::ConnectionHealth
  # itself, per WABA — which account holds a usable token is a row-by-row
  # question and can't be expressed as a WHERE clause on this table.
  def scope(workspace_id)
    return Workspace.where(id: workspace_id) if workspace_id

    Workspace.where(force_mock: false, suspended_at: nil)
  end
end
