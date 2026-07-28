class AddLastEmailedAtToInvitations < ActiveRecord::Migration[8.1]
  def change
    add_column :invitations, :last_emailed_at, :datetime
  end
end
