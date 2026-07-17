class Message < ApplicationRecord
  belongs_to :workspace
  belongs_to :campaign, optional: true
  belongs_to :contact

  DIRECTIONS = %w[outbound inbound].freeze
  STATUSES = %w[queued sent delivered read failed].freeze
  STATUS_ORDER = { "queued" => 0, "sent" => 1, "delivered" => 2, "read" => 3 }.freeze

  validates :direction, inclusion: { in: DIRECTIONS }
  validates :status, inclusion: { in: STATUSES }
  validates :body, presence: true

  scope :outbound, -> { where(direction: "outbound") }
  scope :inbound, -> { where(direction: "inbound") }

  # Receipts can arrive out of order — only ever move status forward.
  def advance_status!(new_status)
    return if new_status == status

    if new_status == "failed"
      update!(status: "failed")
    elsif STATUS_ORDER.fetch(new_status, -1) > STATUS_ORDER.fetch(status, 99)
      update!(status: new_status)
    end
  end
end
