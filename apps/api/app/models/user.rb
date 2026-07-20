class User < ApplicationRecord
  belongs_to :workspace
  has_many :notifications, dependent: :destroy

  has_secure_password

  ROLES = %w[owner member].freeze
  TOKEN_PURPOSE = :api
  TOKEN_TTL = 30.days

  normalizes :email, with: ->(e) { e.strip.downcase }

  validates :name, presence: true
  validates :email, presence: true, uniqueness: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :role, inclusion: { in: ROLES }
  validates :password, length: { minimum: 8 }, allow_nil: true

  # Stateless bearer token (Rails signed id — no extra gems, tamper-proof, expiring).
  def api_token
    signed_id(purpose: TOKEN_PURPOSE, expires_in: TOKEN_TTL)
  end

  def self.from_token(token)
    find_signed(token, purpose: TOKEN_PURPOSE)
  end
end
