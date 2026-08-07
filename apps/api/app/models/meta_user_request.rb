# One lifecycle callback from Meta about one Meta user: they removed the Sandesh
# app (deauthorize) or asked for their data back (data_deletion). Both are
# app-level — the signed_request names a person, not a workspace — so the row is
# recorded first and resolved to a workspace second.
#
# Rows stay `received` until something can resolve them. Recording is
# deliberately not conditional on resolving: an unresolvable deletion request is
# still a record we must be able to produce, and "we couldn't work out who you
# are" is an App Review problem, not a reason to drop the callback.
#
# On the linkage itself (G11): the two ids live in different spaces. The
# signed_request carries the app-scoped id of a PERSON who removed the app;
# Embedded Signup gives us `debug_token`'s `user_id`, which for a business
# integration system user token identifies the SYSTEM USER Meta created for the
# connection — not a human. So a match is possible but not guaranteed, and the
# design has to be correct either way: try the match, act only on exactly one
# hit, and leave everything else for an operator to answer by hand
# (docs/TECH_PROVIDER.md).
class MetaUserRequest < ApplicationRecord
  KINDS = %w[deauthorize data_deletion].freeze
  STATUSES = %w[received completed unresolved].freeze

  belongs_to :workspace, optional: true

  validates :kind, inclusion: { in: KINDS }
  validates :status, inclusion: { in: STATUSES }
  validates :meta_user_id, presence: true
  validates :confirmation_code, presence: true, if: -> { kind == "data_deletion" }

  scope :pending, -> { where(status: "received") }
  # The backlog an operator has to answer: recorded, still nobody attached.
  scope :unlinked, -> { pending.where(workspace_id: nil) }
  scope :recent_first, -> { order(created_at: :desc) }

  # The workspace this Meta user id belongs to, or nil. Exactly one hit or
  # nothing: the same fail-closed rule webhook routing uses (CLAUDE.md). Two
  # workspaces answering to one id means we don't know which customer this is,
  # and guessing would flip a stranger's connection off or hand their deletion
  # request to the wrong operator note.
  def self.workspace_for(meta_user_id)
    id = meta_user_id.to_s.presence or return nil

    workspace_ids = Workspace.where(meta_system_user_id: id).limit(2).pluck(:id)
    workspace_ids |= Waba.where(meta_system_user_id: id).limit(2).pluck(:workspace_id)
    return nil unless workspace_ids.one?

    Workspace.find_by(id: workspace_ids.first)
  end

  # 128 bits: the code is the only credential on the public status page, so it
  # has to be unguessable, not merely unique.
  def self.open_deletion!(meta_user_id:, payload:)
    create!(kind: "data_deletion", meta_user_id:, payload:, confirmation_code: SecureRandom.hex(16))
  end

  def self.record_deauthorization!(meta_user_id:, payload:)
    create!(kind: "deauthorize", meta_user_id:, payload:)
  end
end
