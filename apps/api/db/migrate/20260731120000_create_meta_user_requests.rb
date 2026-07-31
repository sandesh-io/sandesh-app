class CreateMetaUserRequests < ActiveRecord::Migration[8.1]
  def change
    create_table :meta_user_requests do |t|
      t.string :kind, null: false
      # Meta identifies the person, not the workspace — the signed_request carries
      # a Facebook user id and nothing else we can key on.
      t.string :meta_user_id, null: false
      # Data-deletion requests only: the code Meta hands back to the user so they
      # can check status. Deauthorize callbacks have none.
      t.string :confirmation_code
      t.string :status, null: false, default: "received"
      # Null until a Meta user id is actually stored against a connection
      # (Embedded Signup). Recording the request must never depend on being able
      # to resolve it — an unresolvable deletion request is still a legal record.
      t.references :workspace, foreign_key: true
      t.jsonb :payload, null: false, default: {}
      t.datetime :completed_at
      t.timestamps
    end

    add_index :meta_user_requests, :confirmation_code, unique: true, where: "confirmation_code IS NOT NULL"
    add_index :meta_user_requests, :meta_user_id
    add_index :meta_user_requests, %i[kind status]

    add_check_constraint :meta_user_requests,
                         "kind IN ('deauthorize', 'data_deletion')",
                         name: "meta_user_requests_kind_check"
    add_check_constraint :meta_user_requests,
                         "status IN ('received', 'completed', 'unresolved')",
                         name: "meta_user_requests_status_check"
    # A deletion request without a code cannot be looked up by the user Meta
    # sent to the status page — the pairing is an invariant, not a convention.
    add_check_constraint :meta_user_requests,
                         "kind <> 'data_deletion' OR confirmation_code IS NOT NULL",
                         name: "meta_user_requests_deletion_code_check"
  end
end
