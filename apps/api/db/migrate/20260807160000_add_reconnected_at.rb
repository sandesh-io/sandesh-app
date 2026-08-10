# Phase 4: reconnecting after a connection loss must cost the customer nothing.
# `connected_at` was being overwritten with Time.current on every Embedded
# Signup run, so the one thing it recorded — when this customer first connected
# to Sandesh — was destroyed by the act of recovering from a revoked token.
#
# Two columns, two questions: how long has this account been with us, and when
# did it last come back. Deriving either from the other is impossible once the
# original is gone.
class AddReconnectedAt < ActiveRecord::Migration[8.1]
  def change
    add_column :workspaces, :reconnected_at, :datetime
    add_column :wabas, :reconnected_at, :datetime
  end
end
