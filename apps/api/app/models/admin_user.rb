# Platform operator identity — a separate tier from tenant users. Admins have no
# workspace; they exist only for the Admin:: (cross-tenant) surface. No public
# signup: rows come from db/seeds or `rake admin:create`.
class AdminUser < ApplicationRecord
  has_many :admin_audit_logs, dependent: :restrict_with_exception

  has_secure_password

  ROLES = %w[super_admin staff].freeze
  TOKEN_PURPOSE = :admin_api
  TOKEN_TTL = 30.days

  normalizes :email, with: ->(e) { e.strip.downcase }

  validates :name, presence: true
  validates :email, presence: true, uniqueness: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :role, inclusion: { in: ROLES }
  validates :password, length: { minimum: 8 }, allow_nil: true

  # Mirrors User's stateless bearer token but with its own purpose, so an admin
  # token can never authenticate against /v1 and a user token never against /admin.
  generates_token_for TOKEN_PURPOSE, expires_in: TOKEN_TTL do
    password_salt&.last(10)
  end

  def admin_token
    generate_token_for(TOKEN_PURPOSE)
  end

  def self.from_token(token)
    find_by_token_for(TOKEN_PURPOSE, token)
  end

  def super_admin?
    role == "super_admin"
  end
end
