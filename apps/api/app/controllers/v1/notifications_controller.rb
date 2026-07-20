module V1
  # Per-user in-app notifications for the top-bar bell.
  class NotificationsController < ApplicationController
    def index
      scope = current_user.notifications.recent
      render json: {
        items: scope.limit(30).map { |n| serialize(n) },
        unread_count: current_user.notifications.unread.count
      }
    end

    # PATCH /v1/notifications/:id/read
    def read
      n = current_user.notifications.find(params[:id])
      n.update!(read_at: Time.current) unless n.read?
      render json: serialize(n)
    end

    # POST /v1/notifications/read_all
    def read_all
      current_user.notifications.unread.update_all(read_at: Time.current)
      head :no_content
    end

    private

    def serialize(n)
      {
        id: n.id,
        kind: n.kind,
        title: n.title,
        body: n.body,
        link: n.link,
        read: n.read?,
        created_at: n.created_at
      }
    end
  end
end
