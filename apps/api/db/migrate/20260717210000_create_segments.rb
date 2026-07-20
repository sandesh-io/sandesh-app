class CreateSegments < ActiveRecord::Migration[8.1]
  # Saved audience segments — a named, reusable filter over contacts that can be
  # applied on the Contacts page and carried into a campaign as its audience.
  # Criteria mirror the Contacts filter: consent status, 24h-window, tag include/exclude.
  def change
    create_table :segments do |t|
      t.references :workspace, null: false, foreign_key: true   # already indexed
      t.string :name, null: false
      t.string :status, null: false, default: "all"            # all | opted_in | opted_out | unknown
      t.boolean :window_only, null: false, default: false
      t.string :tags_include, array: true, null: false, default: []
      t.string :tags_exclude, array: true, null: false, default: []
      t.timestamps
      t.index %i[workspace_id name], unique: true
      t.check_constraint "status IN ('all','opted_in','opted_out','unknown')", name: "segments_status_check"
    end
  end
end
