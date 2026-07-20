# Team invitations — a pending, tokenised, expiring grant of workspace access.
# Accepted by creating a user in the workspace; one pending invite per email
# (partial unique index) so re-inviting doesn't pile up duplicates.
class CreateInvitations < ActiveRecord::Migration[8.1]
  def change
    create_table :invitations do |t|
      t.references :workspace, null: false, foreign_key: true
      t.references :invited_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.string :email, null: false
      t.string :role, null: false, default: "member"
      t.string :status, null: false, default: "pending"
      t.string :token, null: false
      t.datetime :expires_at, null: false
      t.datetime :accepted_at
      t.timestamps

      t.index :token, unique: true
      t.index %i[workspace_id email], unique: true, where: "status = 'pending'", name: "index_invitations_one_pending_per_email"
      t.check_constraint "role IN ('owner','member')", name: "invitations_role_check"
      t.check_constraint "status IN ('pending','accepted','revoked')", name: "invitations_status_check"
      t.check_constraint "email::text = lower(email::text)", name: "invitations_email_lower_check"
    end
  end
end
