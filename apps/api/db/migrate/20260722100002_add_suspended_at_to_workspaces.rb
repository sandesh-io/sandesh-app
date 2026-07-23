class AddSuspendedAtToWorkspaces < ActiveRecord::Migration[8.1]
  def change
    # Nil = active. Set by the operator console only.
    add_column :workspaces, :suspended_at, :datetime
  end
end
