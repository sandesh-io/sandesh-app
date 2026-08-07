# Phase 2 of onboarding: business verification is one of the five signals the
# connection dashboard promises, and until now nothing ever wrote it — the
# column has held its "unknown" default since the day it shipped.
#
# ConnectionSyncJob now reads `business_verification_status` off the WABA node
# (verified against Meta's live WhatsApp Business Account reference on
# 2026-08-07), and Meta's vocabulary there is ten values wide, not the four we
# guessed. Collapsing them locally would throw away the only distinction that
# tells a customer whether they have to DO something:
# pending_submission (they haven't started) and pending_need_more_info (Meta is
# waiting on their documents) are both "pending" and mean opposite things.
#
# Purely additive: every value the old constraint allowed is still allowed, so
# no row needs rewriting and there is nothing to backfill.
class WidenBusinessVerificationStatuses < ActiveRecord::Migration[8.1]
  CONSTRAINT = "meta_businesses_verification_status_check".freeze

  # Meta's exact vocabulary, lowercased, plus our own "unknown" for a business
  # we have never successfully read.
  STATUSES = %w[
    unknown
    expired failed ineligible not_verified pending pending_need_more_info
    pending_submission rejected revoked verified
  ].freeze

  PREVIOUS_STATUSES = %w[unknown not_verified pending verified failed].freeze

  def up
    swap_constraint(STATUSES)
  end

  def down
    # Anything Meta told us that the old vocabulary can't express becomes
    # "unknown" rather than blocking the rollback on a CHECK violation.
    execute(<<~SQL.squish)
      UPDATE meta_businesses SET verification_status = 'unknown'
      WHERE verification_status NOT IN (#{quoted(PREVIOUS_STATUSES)})
    SQL
    swap_constraint(PREVIOUS_STATUSES)
  end

  private

  def swap_constraint(statuses)
    remove_check_constraint :meta_businesses, name: CONSTRAINT
    add_check_constraint :meta_businesses, "verification_status IN (#{quoted(statuses)})", name: CONSTRAINT
  end

  def quoted(statuses) = statuses.map { |s| "'#{s}'" }.join(", ")
end
