# Phase 4: proactive connection-loss detection. Until now a dead token was only
# discovered by something the customer was already doing — a send returning 190,
# a manual Verify, or a Meta webhook. All three are after the fact.
#
# Meta publishes no expiry for a business integration system user token and
# documents no revocation mechanics (docs/TECH_PROVIDER.md), so a probe is the
# only way to learn before a campaign does. This column is what makes the probe
# auditable: "we checked, and this is when".
class AddWabaHealthCheck < ActiveRecord::Migration[8.1]
  def change
    # When ConnectionHealthJob last PROBED this WABA — distinct from
    # token_verified_at, which only moves when the probe (or a send, or a sync)
    # actually succeeded. Keeping them apart is the difference between "the
    # token worked an hour ago" and "we haven't been able to reach Meta since
    # Tuesday"; collapsing them would make a job that has been failing all week
    # look identical to one that never ran.
    add_column :wabas, :token_checked_at, :datetime
  end
end
