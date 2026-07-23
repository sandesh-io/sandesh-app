module Whatsapp
  module Templates
    # Meta's template statuses → local statuses (CHECK constraint:
    # draft/pending/approved/rejected/paused). IN_APPEAL is still under review
    # from the user's point of view; DISABLED behaves like paused (not sendable,
    # not rejected outright).
    module StatusMap
      MAP = {
        "APPROVED" => "approved",
        "PENDING" => "pending",
        "IN_APPEAL" => "pending",
        "REJECTED" => "rejected",
        "PAUSED" => "paused",
        "DISABLED" => "paused"
      }.freeze

      def self.local_for(meta_status) = MAP[meta_status.to_s.upcase]
    end
  end
end
