class User < ApplicationRecord
  belongs_to :workspace
  has_many :notifications, dependent: :destroy

  # A personal line whose owner leaves goes back to the team: demote to shared
  # BEFORE the row deletes, so the FK nullify never strands a "personal" line
  # with no assignee and inbound routing falls back to Inbox::Router cleanly.
  before_destroy :demote_personal_lines

  has_secure_password

  ROLES = %w[owner member].freeze
  TOKEN_PURPOSE = :api
  TOKEN_TTL = 30.days

  normalizes :email, with: ->(e) { e.strip.downcase }

  validates :name, presence: true
  validates :email, presence: true, uniqueness: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :role, inclusion: { in: ROLES }
  validates :password, length: { minimum: 8 }, allow_nil: true

  # Stateless bearer token (no extra gems, tamper-proof, expiring). The block is
  # signed into the token, so changing the password invalidates every token already
  # issued to this user — the only server-side revocation a stateless scheme allows.
  generates_token_for TOKEN_PURPOSE, expires_in: TOKEN_TTL do
    password_salt&.last(10)
  end

  def api_token
    generate_token_for(TOKEN_PURPOSE)
  end

  def self.from_token(token)
    find_by_token_for(TOKEN_PURPOSE, token)
  end

  def owner?
    role == "owner"
  end

  # Operator take-down of one account (admin console). Enforced per-request in
  # authenticate! and at login — tokens are stateless, so a flag check at every
  # entry point is the only way a disable takes effect immediately.
  def disabled?
    disabled_at.present?
  end

  def disable!
    update!(disabled_at: disabled_at || Time.current)
  end

  def enable!
    update!(disabled_at: nil)
  end

  private

  def demote_personal_lines
    PhoneNumber.where(assigned_user_id: id)
               .update_all(purpose: "shared", assigned_user_id: nil, updated_at: Time.current)
  end
end
