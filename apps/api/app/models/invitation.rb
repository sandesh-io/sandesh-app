class Invitation < ApplicationRecord
  belongs_to :workspace
  belongs_to :invited_by, class_name: "User", optional: true

  ROLES = %w[owner member].freeze
  STATUSES = %w[pending accepted revoked].freeze
  TTL = 7.days
  RESEND_COOLDOWN = 1.minute

  normalizes :email, with: ->(e) { e.to_s.strip.downcase }

  validates :email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :role, inclusion: { in: ROLES }
  validates :status, inclusion: { in: STATUSES }

  before_validation :set_defaults, on: :create

  scope :pending, -> { where(status: "pending") }

  def active? = status == "pending" && !expired?
  def expired? = expires_at.present? && expires_at.past?
  def resendable? = active? && (last_emailed_at.nil? || last_emailed_at < RESEND_COOLDOWN.ago)

  # Enqueue the invite email and record that we tried. Delivery is async (GoodJob),
  # so a bad mail server never fails the request that created the invite — the owner
  # can still share the link by hand.
  def deliver_email!
    return false unless active?

    InvitationMailer.invite(self).deliver_later
    update!(last_emailed_at: Time.current)
    true
  rescue StandardError => e
    # Enqueue failed (mailer misconfigured, queue down). The invite itself is valid
    # and the owner can copy the link — don't fail their request over email.
    Rails.logger.error("[invitation #{id}] could not enqueue invite email: #{e.class}: #{e.message}")
    false
  end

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
