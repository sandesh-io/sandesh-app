class CreateUsers < ActiveRecord::Migration[8.1]
  def change
    create_table :users do |t|
      t.references :workspace, null: false, foreign_key: { on_delete: :cascade }
      t.string :name, null: false
      t.string :email, null: false
      t.string :password_digest, null: false
      t.string :role, null: false, default: "member"
      t.timestamps
      t.check_constraint "role IN ('owner','member')", name: "users_role_check"
      t.check_constraint "email = lower(email)", name: "users_email_lower_check"
    end
    # Email is globally unique (login identifier), case already normalized by CHECK.
    add_index :users, :email, unique: true
  end
end
