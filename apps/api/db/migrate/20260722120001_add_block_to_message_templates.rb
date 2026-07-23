class AddBlockToMessageTemplates < ActiveRecord::Migration[8.1]
  def change
    # Operator policy take-down. Deliberately separate from `status`, which Meta
    # owns (draft/pending/approved/rejected/paused) — same pattern as
    # workspaces.suspended_at. Nil = not blocked.
    add_column :message_templates, :blocked_at, :datetime
    add_column :message_templates, :blocked_reason, :string
  end
end
