module Inbox
  # Picks the member who owns a customer thread when the workspace runs a private
  # inbox. Only consulted on that setting — a shared inbox leaves threads
  # unassigned until someone claims them, which is the point of a team inbox.
  class Router
    def initialize(workspace)
      @workspace = workspace
    end

    # Returns a user id, and only returns nil when the workspace has nobody who
    # could log in. "Nobody" is not a routing outcome in a private inbox: an
    # unassigned thread is invisible to every member, so a customer message would
    # sit unread until the owner happened to look at the needs-owner list.
    def owner_for(contact_id)
      sticky(contact_id) || least_loaded
    end

    private

    attr_reader :workspace

    # Whoever already holds this contact's thread keeps it, so switching the
    # setting on — or re-routing a row the router previously failed to place —
    # never reshuffles live work between members.
    def sticky(contact_id)
      workspace.conversations.where(contact_id:).where.not(assigned_user_id: nil).pick(:assigned_user_id)
    end

    # Fewest unresolved threads wins; user id breaks ties so routing is
    # deterministic rather than dependent on row order. Disabled accounts are
    # skipped — they cannot log in, so routing to one is the same black hole as
    # leaving the thread unassigned.
    def least_loaded
      load_by_user = workspace.conversations.where.not(status: "resolved")
                              .where.not(assigned_user_id: nil).group(:assigned_user_id).count
      candidates = workspace.users.where(disabled_at: nil).pluck(:id)
      candidates.min_by { |id| [ load_by_user[id] || 0, id ] }
    end
  end
end
