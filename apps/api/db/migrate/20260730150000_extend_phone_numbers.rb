# The multi-number product surface: a line can be shared (team inbox), personal
# (one member's front door — Design A in discussion #41), or the dedicated
# campaign sender that keeps marketing blast-radius off conversational lines.
class ExtendPhoneNumbers < ActiveRecord::Migration[8.1]
  def change
    add_column :phone_numbers, :display_name, :string
    add_column :phone_numbers, :purpose, :string, null: false, default: "shared"
    # Meta's per-number rating, mirrored by PhoneNumberSync — the campaign
    # line's own health, not the workspace-level rollup.
    add_column :phone_numbers, :quality_rating, :string
    # No "personal requires assignee" CHECK on purpose: it would deadlock with
    # this FK's nullify on user deletion. App-level invariant instead —
    # PhoneNumber validates it, and User#demote_personal_lines keeps deletes
    # coherent.
    add_reference :phone_numbers, :assigned_user,
                  foreign_key: { to_table: :users, on_delete: :nullify }

    add_check_constraint :phone_numbers,
                         "purpose IN ('shared', 'personal', 'campaign')",
                         name: "phone_numbers_purpose_check"
    # One campaign sender per workspace: "which line do campaigns leave from"
    # must have exactly one answer.
    add_index :phone_numbers, :workspace_id, unique: true,
              where: "purpose = 'campaign'", name: "index_phone_numbers_one_campaign_line"

    # The line a blast leaves from is pinned at dispatch — re-tagging lines
    # mid-send must not split one campaign across two sender numbers.
    add_reference :campaigns, :phone_number, foreign_key: true
  end
end
