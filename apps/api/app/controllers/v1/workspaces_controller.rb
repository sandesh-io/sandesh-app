module V1
  # /v1/workspace — the business identity behind the workspace.
  # Only an owner may rename it; members get a 403 so the UI can render read-only.
  class WorkspacesController < ApplicationController
    before_action :require_owner!, only: %i[update destroy]

    def show
      render json: serialize(current_workspace)
    end

    def update
      ws = current_workspace
      ws.name = params[:name] if params.key?(:name)
      ws.inbox_visibility = params[:inbox_visibility] if params.key?(:inbox_visibility)
      going_private = ws.inbox_visibility_changed? && ws.private_inbox?
      ws.save!
      backfill_owners!(ws) if going_private
      render json: serialize(ws)
    end

    # DELETE /v1/workspace — permanently remove the workspace and all its data.
    # Requires the caller to echo the workspace name, so it can't fire by accident.
    def destroy
      ws = current_workspace
      unless params[:confirm].to_s == ws.name
        return render json: { error: "Type the workspace name exactly to confirm deletion." }, status: :unprocessable_entity
      end

      ws.destroy!
      head :no_content
    end

    private

    def require_owner!
      return if current_user.role == "owner"

      render json: { error: "Only the workspace owner can change this." }, status: :forbidden
    end

    # Every thread that has no owner the moment the inbox goes private becomes
    # invisible to every member at once, so placing them is part of the flip, not
    # a follow-up. Load is computed once and tracked in memory: calling the router
    # per row would be two queries per conversation.
    def backfill_owners!(ws)
      candidates = ws.users.where(disabled_at: nil).pluck(:id)
      return if candidates.empty?

      live_load = ws.conversations.where.not(status: "resolved").where.not(assigned_user_id: nil)
                    .group(:assigned_user_id).count
      load = candidates.index_with { |id| live_load[id] || 0 }

      ws.conversations.unassigned.order(:id).find_each do |convo|
        winner = load.min_by { |id, count| [ count, id ] }.first
        convo.update_columns(assigned_user_id: winner, updated_at: Time.current)
        load[winner] += 1 unless convo.status == "resolved" # closed threads aren't workload
      end
    end

    def serialize(ws)
      {
        id: ws.id,
        name: ws.name,
        mode: ws.live? ? "live" : "mock", # derived — the stored column can lag until the next save
        inbox_visibility: ws.inbox_visibility,
        created_at: ws.created_at,
        member_count: ws.users.count
      }
    end
  end
end
