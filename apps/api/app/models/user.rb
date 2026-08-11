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
  CABLE_TOKEN_PURPOSE = :cable
  CABLE_TOKEN_TTL = 1.minute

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

  # A WebSocket handshake cannot carry an Authorization header, so the cable
  # URL has to carry the credential — and a URL is the one place a 30-day
  # session token must never go (proxy logs, cloudflared logs, Referer). This
  # is a separate, single-purpose, one-minute credential minted per connection
  # attempt: leaking one buys an attacker a socket for under a minute, never a
  # session. Distinct purpose, so an api token cannot be replayed as a ticket
  # and a ticket cannot be replayed against /v1.
  generates_token_for CABLE_TOKEN_PURPOSE, expires_in: CABLE_TOKEN_TTL do
    password_salt&.last(10)
  end

  def api_token
    generate_token_for(TOKEN_PURPOSE)
  end

  def self.from_token(token)
    find_by_token_for(TOKEN_PURPOSE, token)
  end

  def cable_ticket
    generate_token_for(CABLE_TOKEN_PURPOSE)
  end

  def self.from_cable_ticket(ticket)
    find_by_token_for(CABLE_TOKEN_PURPOSE, ticket)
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
