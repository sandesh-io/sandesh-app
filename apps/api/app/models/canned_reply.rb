class CannedReply < ApplicationRecord
  belongs_to :workspace

  SHORTCUT_FORMAT = /\A[a-z0-9_]+\z/

  validates :shortcut, presence: true,
                       format: { with: SHORTCUT_FORMAT, message: "must be lowercase letters, numbers, underscores" },
                       uniqueness: { scope: :workspace_id }
  validates :title, presence: true
  validates :body, presence: true

  # {{name}} → the contact's first name, so a saved reply can still personalize.
  def render(contact)
    body.gsub("{{name}}", contact.name.to_s.split.first.to_s)
  end
end
