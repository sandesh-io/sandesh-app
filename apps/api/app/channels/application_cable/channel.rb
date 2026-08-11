module ApplicationCable
  class Channel < ActionCable::Channel::Base
    # Connection::find_verified_user checks the operator kill switches once, at
    # handshake. A socket then lives for hours, so without this a disabled user
    # or a suspended workspace would keep streaming until the browser closed —
    # the exact hole ApplicationController#authenticate! avoids by re-checking
    # every request. Re-check on a timer instead: one indexed lookup per
    # subscription per interval, and it inherits into every channel.
    KILL_SWITCH_INTERVAL = 5.minutes

    periodically :enforce_kill_switches, every: KILL_SWITCH_INTERVAL

    private

    def enforce_kill_switches
      user = User.find_by(id: current_user.id)
      return if user && !user.disabled? && !user.workspace.suspended?

      # reconnect: false — the client must not loop against a door that is now
      # locked. A re-login (or an operator re-enabling the account) is what
      # reopens it.
      connection.close(reason: "unauthorized", reconnect: false)
    end
  end
end
