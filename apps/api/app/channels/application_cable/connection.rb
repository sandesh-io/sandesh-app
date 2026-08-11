module ApplicationCable
  # Authentication for every WebSocket. Mirrors ApplicationController#authenticate!
  # deliberately — same operator kill switches, same fail-closed posture — but
  # over a different credential, because a handshake carries no Authorization
  # header (see User#cable_ticket).
  #
  # Rejecting closes the socket. The client treats that as "ticket expired",
  # mints a new one and retries, so a rejection is never a dead end for a user
  # whose session is still valid.
  class Connection < ActionCable::Connection::Base
    identified_by :current_user, :current_workspace

    def connect
      user = find_verified_user
      self.current_user = user
      self.current_workspace = user.workspace
    end

    private

    def find_verified_user
      ticket = request.params[:ticket].presence
      user = ticket && User.from_cable_ticket(ticket)
      reject_unauthorized_connection unless user

      # A disable or a suspension has to land on live sockets too. Tickets are
      # short, but a socket opened a minute before the switch flips would
      # otherwise keep streaming until the browser closes it.
      reject_unauthorized_connection if user.disabled? || user.workspace.suspended?

      user
    end
  end
end
