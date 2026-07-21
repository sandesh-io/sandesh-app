module V1
  # Team membership. Listing is open to any member; changing roles or removing
  # people is owner-only, and the workspace can never be left without an owner.
  class TeamController < ApplicationController
    before_action :require_owner!, only: %i[update destroy]

    def index
      members = current_workspace.users.order(created_at: :asc).map { |u| serialize(u) }
      render json: members
    end

    # PATCH /v1/team/:id  { role }
    def update
      user = current_workspace.users.find(params[:id])
      new_role = params[:role].to_s
      return render json: { error: "Unknown role." }, status: :unprocessable_entity unless User::ROLES.include?(new_role)

      if user.role == "owner" && new_role != "owner" && owner_count <= 1
        return render json: { error: "The workspace must keep at least one owner." }, status: :unprocessable_entity
      end

      user.update!(role: new_role)
      render json: serialize(user)
    end

    # POST /v1/team/leave — the signed-in user leaves the workspace themselves
    def leave
      if current_user.role == "owner" && owner_count <= 1
        return render json: { error: "You're the only owner — make someone else an owner before leaving." }, status: :unprocessable_entity
      end

      current_user.destroy!
      head :no_content
    rescue ActiveRecord::InvalidForeignKey
      render json: { error: "You have notes or activity that must be reassigned before you can leave." }, status: :unprocessable_entity
    end

    # DELETE /v1/team/:id — remove a member
    def destroy
      user = current_workspace.users.find(params[:id])
      return render json: { error: "You can't remove yourself." }, status: :unprocessable_entity if user.id == current_user.id
      if user.role == "owner" && owner_count <= 1
        return render json: { error: "The workspace must keep at least one owner." }, status: :unprocessable_entity
      end

      user.destroy!
      head :no_content
    rescue ActiveRecord::InvalidForeignKey
      render json: { error: "This member has notes or activity that must be reassigned before they can be removed." }, status: :unprocessable_entity
    end

    private

    def require_owner!
      return if current_user.role == "owner"

      render json: { error: "Only the workspace owner can manage the team." }, status: :forbidden
    end

    def owner_count = current_workspace.users.where(role: "owner").count

    def serialize(u)
      {
        id: u.id,
        name: u.name,
        email: u.email,
        role: u.role,
        is_you: u.id == current_user.id,
        joined_at: u.created_at
      }
    end
  end
end
