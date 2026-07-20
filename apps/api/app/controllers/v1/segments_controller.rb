module V1
  class SegmentsController < ApplicationController
    def index
      render json: current_workspace.segments.order(:name).map { |s| serialize(s) }
    end

    def create
      segment = current_workspace.segments.new(segment_params)
      segment.save!
      render json: serialize(segment), status: :created
    end

    def update
      segment = current_workspace.segments.find(params[:id])
      segment.update!(segment_params)
      render json: serialize(segment)
    end

    def destroy
      current_workspace.segments.find(params[:id]).destroy!
      head :no_content
    end

    private

    def segment_params
      params.permit(:name, :status, :window_only, tags_include: [], tags_exclude: [])
    end

    def serialize(segment)
      segment.as_json(only: %i[id name status window_only tags_include tags_exclude created_at])
    end
  end
end
