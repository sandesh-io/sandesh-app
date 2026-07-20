class Invitation < ApplicationRecord
  belongs_to :workspace
  belongs_to :invited_by, class_name: "User", optional: true

  ROLES = %w[owner member].freeze
  STATUSES = %w[pending accepted revoked].freeze
  TTL = 7.days

  normalizes :email, with: ->(e) { e.to_s.strip.downcase }

  validates :email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :role, inclusion: { in: ROLES }
  validates :status, inclusion: { in: STATUSES }

  before_validation :set_defaults, on: :create

  scope :pending, -> { where(status: "pending") }

  def active? = status == "pending" && !expired?
  def expired? = expires_at.present? && expires_at.past?

  def accept!(name:, password:)
    transaction do
      user = workspace.users.create!(name:, email:, password:, role:)
      update!(status: "accepted", accepted_at: Time.current)
      if invited_by
        Notification.create!(
          user: invited_by, workspace:, kind: "member_joined",
          title: "#{user.name} joined your workspace", body: "Accepted your invitation to join as #{role}.", link: "/settings"
        )
      end
      user
    end
  end

  private

  def set_defaults
    self.token ||= SecureRandom.urlsafe_base64(24)
    self.expires_at ||= TTL.from_now
    self.status ||= "pending"
  end
end
