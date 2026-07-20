class Notification < ApplicationRecord
  belongs_to :user
  belongs_to :workspace

  KINDS = %w[campaign_completed member_joined inbound_message system].freeze

  validates :kind, inclusion: { in: KINDS }
  validates :title, presence: true

  scope :unread, -> { where(read_at: nil) }
  scope :recent, -> { order(created_at: :desc) }

  def read? = read_at.present?

  # Fan a notification out to every member of a workspace (e.g. a campaign
  # finishing). Skips nobody — each user gets their own row and read state.
  def self.broadcast(workspace:, kind:, title:, body: nil, link: nil)
    workspace.users.find_each do |u|
      create!(user: u, workspace:, kind:, title:, body:, link:)
    end
  end
end
