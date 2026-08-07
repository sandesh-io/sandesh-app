# Phase 3: removing a line. Meta-side removal is a deregistration, not a
# deletion — the number stops being able to send, and everything the customer
# ever said on it stays exactly where it was.
#
# Deleting the row instead would be a data-loss bug wearing a feature's clothes:
# conversations are unique per (phone_number_id, contact_id) and messages carry
# phone_number_id NOT NULL, so dropping the line orphans every thread that ran
# on it. Both associations are already `dependent: :restrict_with_error` for
# that reason; this column is what lets the product say "removed" without
# fighting that restriction.
class AddPhoneNumberDeactivation < ActiveRecord::Migration[8.1]
  def change
    # NULL = live. Set = deregistered at Meta and retired locally; the row and
    # its history stay readable, the line sends nothing.
    add_column :phone_numbers, :deactivated_at, :datetime
  end
end
