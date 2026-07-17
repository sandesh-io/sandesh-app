class MessageRate < ApplicationRecord
  CATEGORIES = %w[MARKETING UTILITY AUTHENTICATION].freeze

  validates :category, inclusion: { in: CATEGORIES }
  validates :market, presence: true
  validates :price_micros, numericality: { greater_than_or_equal_to: 0 }

  # Price for a category+market at a given date, falling back to the DEFAULT market.
  # Returns USD micros (millionths of a dollar) per delivered message.
  def self.price_micros_for(category:, market: "DEFAULT", on: Date.current)
    lookup = ->(m) { where(category:, market: m).where(effective_from: ..on).order(effective_from: :desc).first }
    (lookup.call(market) || lookup.call("DEFAULT"))&.price_micros || 0
  end

  # Map a wa_id (E.164 digits) to a pricing market bucket.
  def self.market_for(wa_id)
    case wa_id.to_s
    when /\A61/ then "AU"
    when /\A44/ then "GB"
    when /\A977/ then "NP"
    else "DEFAULT"
    end
  end
end
