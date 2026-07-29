class AddInboxVisibilityToWorkspaces < ActiveRecord::Migration[8.1]
  def change
    # "shared" keeps every existing workspace on the team inbox it already has —
    # the whole feature is inert until an owner opts in.
    add_column :workspaces, :inbox_visibility, :string, default: "shared", null: false

    add_check_constraint :workspaces, "inbox_visibility IN ('shared','private')",
                         name: "workspaces_inbox_visibility_check"
  end
end
