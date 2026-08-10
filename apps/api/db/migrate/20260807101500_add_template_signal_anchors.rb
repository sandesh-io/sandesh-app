# Phase 2 of onboarding: Meta pushes two more facts about a template after it is
# approved — how well it is performing (quality) and what it is actually being
# billed as (category). Both arrive as their own webhook, out of order and
# redelivered on retry, so each needs its own anchor.
#
# No new quality column: message_templates.quality_rating already exists and is
# already fed from the Graph read (Whatsapp::Templates::Import). The webhook is a
# second writer for the same fact, not a new fact.
#
# Field names and payload shapes verified against Meta's live webhook reference
# (message_template_quality_update, template_category_update) on 2026-08-07.
class AddTemplateSignalAnchors < ActiveRecord::Migration[8.1]
  def change
    # Meta's clock (entry.time) for the quality event that last wrote
    # quality_rating. Without it a redelivered GREEN silently overwrites the RED
    # that arrived after it, and the customer stops seeing the warning that
    # their template is about to be paused.
    add_column :message_templates, :quality_updated_at, :datetime

    # Same, for category. Separate column and not one shared anchor: these are
    # two independent event streams on the same row, and a quality event must
    # never make a category event look stale.
    add_column :message_templates, :category_updated_at, :datetime

    # When Meta says it WILL re-categorise this template (the "impending" shape
    # of template_category_update, sent ~24h ahead). Kept because the customer
    # is being told about a billing change on a date, and that date has to
    # survive the notification being dismissed.
    add_column :message_templates, :pending_category, :string
    add_column :message_templates, :pending_category_at, :datetime
  end
end
