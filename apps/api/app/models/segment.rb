class Segment < ApplicationRecord
  belongs_to :workspace

  STATUSES = %w[all opted_in opted_out unknown].freeze

  validates :name, presence: true, uniqueness: { scope: :workspace_id, case_sensitive: false }
  validates :status, inclusion: { in: STATUSES }

  before_validation :tidy_tags

  private

  def tidy_tags
    self.tags_include = Array(tags_include).map { |t| t.to_s.strip }.reject(&:empty?).uniq
    self.tags_exclude = Array(tags_exclude).map { |t| t.to_s.strip }.reject(&:empty?).uniq
  end
end
