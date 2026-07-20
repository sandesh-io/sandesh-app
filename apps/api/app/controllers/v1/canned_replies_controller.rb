module V1
  class CannedRepliesController < ApplicationController
    def index
      render json: current_workspace.canned_replies.order(:shortcut)
    end

    def create
      reply = current_workspace.canned_replies.create!(reply_params)
      render json: reply, status: :created
    end

    def update
      reply = current_workspace.canned_replies.find(params[:id])
      reply.update!(reply_params)
      render json: reply
    end

    def destroy
      current_workspace.canned_replies.find(params[:id]).destroy!
      head :no_content
    end

    private

    def reply_params
      params.permit(:shortcut, :title, :body).tap do |p|
        p[:shortcut] = p[:shortcut].to_s.strip.downcase.gsub(/\s+/, "_") if p.key?(:shortcut)
      end
    end
  end
end
