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
      ws.save!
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

    def serialize(ws)
      {
        id: ws.id,
        name: ws.name,
        mode: ws.live? ? "live" : "mock", # derived — the stored column can lag until the next save
        created_at: ws.created_at,
        member_count: ws.users.count
      }
    end
  end
end
