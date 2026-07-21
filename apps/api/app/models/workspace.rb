class Workspace < ApplicationRecord
  has_many :users, dependent: :destroy
  has_many :invitations, dependent: :destroy
  has_many :notifications, dependent: :destroy
  has_many :contacts, dependent: :destroy
  has_many :conversations, dependent: :destroy
  has_many :canned_replies, dependent: :destroy
  has_many :message_templates, dependent: :destroy
  has_many :campaigns, dependent: :destroy
  has_many :messages, dependent: :destroy
  has_many :segments, dependent: :destroy

  MODES = %w[mock live].freeze
  QUALITY_RATINGS = %w[GREEN YELLOW RED].freeze

  encrypts :access_token

  validates :name, presence: true
  validates :mode, inclusion: { in: MODES }
  validates :quality_rating, inclusion: { in: QUALITY_RATINGS }

  before_save :sync_mode_column

  # Live is a fact, not a setting: a workspace is live exactly when credentials
  # resolve (workspace columns or ENV) and it isn't pinned to mock. Filling in
  # `.env` flips the whole product to live with no further toggles — and a
  # workspace can never claim "live" while silently sending through the mock.
  def live? = !force_mock? && credentials.configured?

  def credentials = Whatsapp::Credentials.for(self)

  private

  # The mode column stays for back-compat (CHECK constraint, existing queries)
  # but is derived — no code branches on it.
  def sync_mode_column
    self.mode = live? ? "live" : "mock"
  end
end
