class EnrichTemplates < ActiveRecord::Migration[8.1]
  def change
    change_table :message_templates, bulk: true do |t|
      # HEADER — none | text | image | video | document (Meta component)
      t.string :header_type, null: false, default: "none"
      t.string :header_text  # only when header_type = text (≤60 chars)

      # FOOTER — short static text (≤60 chars)
      t.string :footer_text

      # BUTTONS — up to 10: [{type: quick_reply|url|phone, text, url?, phone?}]
      t.jsonb :buttons, null: false, default: []

      # SAMPLE VALUES for {{1}}, {{2}}… — Meta requires examples to approve
      t.jsonb :sample_values, null: false, default: []

      # Per-template quality rating from Meta (GREEN/YELLOW/RED/UNKNOWN)
      t.string :quality_rating, null: false, default: "UNKNOWN"

      t.check_constraint "header_type IN ('none','text','image','video','document')",
                         name: "templates_header_type_check"
    end
  end
end
