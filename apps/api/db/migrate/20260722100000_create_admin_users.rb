class CreateAdminUsers < ActiveRecord::Migration[8.1]
  def change
    create_table :admin_users do |t|
      t.string :email, null: false
      t.string :name, null: false
      t.string :password_digest, null: false
      t.string :role, null: false, default: "super_admin"
      t.timestamps
      t.check_constraint "role IN ('super_admin','staff')", name: "admin_users_role_check"
      t.check_constraint "email = lower(email)", name: "admin_users_email_lower_check"
    end
    add_index :admin_users, :email, unique: true
  end
end
