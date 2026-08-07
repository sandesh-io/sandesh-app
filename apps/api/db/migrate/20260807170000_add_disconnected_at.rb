# Customer-initiated disconnect. `connection_status` says a workspace is
# disconnected; this says when, which is the part that matters afterwards — the
# data is all still there, and "when did they turn it off" is the first question
# anyone asks about a workspace that stopped sending.
class AddDisconnectedAt < ActiveRecord::Migration[8.1]
  def change
    add_column :workspaces, :disconnected_at, :datetime
    add_column :wabas, :disconnected_at, :datetime
  end
end
