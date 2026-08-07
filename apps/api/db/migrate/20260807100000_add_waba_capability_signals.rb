# Phase 2 of onboarding: the WABA-level signals the connection dashboard claims
# to show but has no source for. Meta pushes both as webhooks on the WABA node,
# so they land on the WABA row — not on a phone number, and not on the workspace.
#
# Field names and payload shapes verified against Meta's live webhook reference
# (business_capability_update, account_review_update) on 2026-08-07.
class AddWabaCapabilitySignals < ActiveRecord::Migration[8.1]
  def change
    # Meta's daily-conversation tier for the whole business portfolio
    # (TIER_250 … TIER_UNLIMITED), from `business_capability_update`.
    #
    # Deliberately NOT the same axis as phone_numbers.messaging_tier: that one
    # is a single line's throughput, pushed by phone_number_quality_update.
    # business_capability_update carries no display_phone_number at all, so
    # writing it onto a line would mean guessing which line it described.
    add_column :wabas, :messaging_tier, :string
    # How many numbers this account may hold. Meta sends exactly one of
    # max_phone_numbers_per_waba / max_phone_numbers_per_business depending on
    # the tier; both answer the same operational question ("can I add a line?"),
    # so both land here.
    add_column :wabas, :max_phone_numbers, :integer
    # Meta's clock (entry.time) for the capability event that last wrote the two
    # columns above. Webhooks arrive out of order and are redelivered on retry —
    # without an anchor, a stale redelivery silently downgrades a live account's
    # tier. Same discipline as Message#advance_status!, expressed on a timestamp
    # because tiers move both ways and a monotonic ladder would be a lie.
    add_column :wabas, :capability_updated_at, :datetime

    # account_review_status already exists (written at connect time by
    # Meta::EmbeddedSignup). This is the anchor for the webhook that updates it,
    # for the same out-of-order reason.
    add_column :wabas, :account_review_at, :datetime
  end
end
