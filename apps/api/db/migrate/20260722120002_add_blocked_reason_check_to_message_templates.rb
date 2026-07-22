class AddBlockedReasonCheckToMessageTemplates < ActiveRecord::Migration[8.1]
  def change
    # A takedown without a recorded reason is worthless as evidence — enforce
    # the invariant in the DB, not just the admin controller.
    add_check_constraint :message_templates, "blocked_at IS NULL OR blocked_reason IS NOT NULL",
                         name: "templates_blocked_reason_check"
  end
end
