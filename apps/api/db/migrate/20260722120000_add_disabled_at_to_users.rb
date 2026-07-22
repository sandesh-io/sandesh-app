class AddDisabledAtToUsers < ActiveRecord::Migration[8.1]
  def change
    # Operator take-down of a single account. Nil = active.
    add_column :users, :disabled_at, :datetime
  end
end
