module V1
  # Mints the one-minute credential the WebSocket handshake carries in its query
  # string. The long-lived bearer token stays in the Authorization header of
  # this ordinary HTTPS call and never reaches a URL. See User#cable_ticket and
  # docs/REALTIME.md.
  class CableTicketsController < ApplicationController
    # POST /v1/cable_ticket
    def create
      render json: {
        ticket: current_user.cable_ticket,
        expires_in: User::CABLE_TOKEN_TTL.to_i
      }
    end
  end
end
