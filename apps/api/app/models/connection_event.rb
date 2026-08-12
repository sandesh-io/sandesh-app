# One WABA connection state change, append-only. Never updated, never deleted:
# the value of this table is entirely in the transitions nobody was watching.
#
# Written by Waba's own callback rather than by each caller, because the six
# places that flip a connection status (send failure, health probe, webhook,
# verify button, deauthorize callback, reconnect) would each have to remember —
# and the one that forgot would be invisible until an incident review.
class ConnectionEvent < ApplicationRecord
  belongs_to :waba
  belongs_to :workspace

  validates :to_status, inclusion: { in: Workspace::CONNECTION_STATUSES }
  validates :from_status, inclusion: { in: Workspace::CONNECTION_STATUSES }, allow_nil: true

  scope :recent_first, -> { order(created_at: :desc) }

  # A drop out of "connected" — the transitions worth paging someone about, as
  # opposed to the connecting/connected chatter of a normal signup.
  scope :losses, -> { where(to_status: %w[connection_lost disconnected]) }
end
