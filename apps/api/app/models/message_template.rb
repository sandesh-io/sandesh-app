class MessageTemplate < ApplicationRecord
  belongs_to :workspace
  has_many :campaigns, dependent: :restrict_with_error

  CATEGORIES = %w[MARKETING UTILITY AUTHENTICATION].freeze
  STATUSES = %w[draft pending approved rejected paused].freeze
  HEADER_TYPES = %w[none text image video document].freeze
  BUTTON_TYPES = %w[quick_reply url phone].freeze
  NAME_FORMAT = /\A[a-z0-9_]+\z/

  # Meta component limits
  BODY_MAX = 1024
  HEADER_TEXT_MAX = 60
  FOOTER_MAX = 60
  BUTTON_TEXT_MAX = 25
  MAX_BUTTONS = 10

  validates :name, presence: true,
                   format: { with: NAME_FORMAT, message: "must be lowercase_snake (Meta's format)" },
                   uniqueness: { scope: %i[workspace_id language] }
  validates :language, presence: true
  validates :category, inclusion: { in: CATEGORIES }
  validates :status, inclusion: { in: STATUSES }
  validates :header_type, inclusion: { in: HEADER_TYPES }
  validates :body, presence: true, length: { maximum: BODY_MAX }
  validates :header_text, length: { maximum: HEADER_TEXT_MAX }, allow_blank: true
  validates :footer_text, length: { maximum: FOOTER_MAX }, allow_blank: true
  validate :marketing_body_includes_opt_out, if: :authoring_copy?
  validate :authentication_body_has_code_slot, if: :authoring_copy?
  validate :buttons_are_valid
  # Mirrors the DB CHECK: a platform takedown always carries its reason.
  validates :blocked_reason, presence: true, if: -> { blocked_at.present? }

  # Meta accepts edits only for templates it has already judged — APPROVED,
  # REJECTED and PAUSED; a PENDING one is mid-review and locked. Rejected and
  # paused edits are unlimited, which is the repair loop customers actually
  # need. APPROVED is deliberately excluded: Meta caps those at 1 edit per 24h
  # and 10 per 30 days, a budget Sandesh doesn't track, so we would burn a
  # customer's allowance without being able to tell them what's left. Drafts
  # never reached Meta and are ours alone.
  EDITABLE_STATUSES = %w[draft rejected paused].freeze

  # Narrower than editable, on purpose. Deleting an APPROVED template locks its
  # name at Meta for 30 days, which strands anyone who deletes to "start over"
  # with the same name. Rejected and draft carry no such lock.
  DELETABLE_STATUSES = %w[draft rejected].freeze

  scope :approved, -> { where(status: "approved") }

  # Meta shapes these end to end — see Templates::Payload and Client#send_template.
  def authentication? = category == "AUTHENTICATION"

  # A platform take-down outranks both: the operator blocked this row for a
  # policy reason, and letting the tenant edit or delete it away would erase
  # the thing being enforced against.
  def editable? = !blocked? && EDITABLE_STATUSES.include?(status)
  def deletable? = !blocked? && DELETABLE_STATUSES.include?(status)

  # Meta fixes a template's name and language at creation; only an unsubmitted
  # row can still be renamed.
  def renamable? = meta_template_id.blank?

  # Operator policy take-down (admin console). Distinct from Meta's status.
  def blocked?
    blocked_at.present?
  end

  def block!(reason)
    update!(blocked_at: blocked_at || Time.current, blocked_reason: reason)
  end

  def unblock!
    update!(blocked_at: nil, blocked_reason: nil)
  end

  # Meta rejects most marketing templates without an opt-out line, and
  # AU Spam Act / UK PECR require a working unsubscribe anyway.
  # Meta accepts the opt-out in the body, the footer, or a Stop quick-reply button.
  OPT_OUT = /stop|unsubscribe|opt.?out/i

  # Public because it is asked twice for different reasons: as a validation on
  # templates we author, and as a check on templates Meta re-categorises INTO
  # marketing behind our back (WebhookProcessJob), where the validation never runs.
  def opt_out_present?
    body.to_s.match?(OPT_OUT) ||
      footer_text.to_s.match?(OPT_OUT) ||
      Array(buttons).any? { |b| b["type"] == "quick_reply" && b["text"].to_s.match?(OPT_OUT) }
  end

  # The send-side gate. Meta re-categorising an approved template into MARKETING
  # (template_category_update) produces exactly this row: marketing content with
  # no unsubscribe. AU Spam Act 2003 s18 and UK PECR reg 22(3)(c) require the
  # opt-out to be IN the message and are NOT discharged by holding consent — so
  # this has to stop the send, not merely warn. Checked at the send path rather
  # than as a validation because the row must still be writable: Meta's own
  # PAUSED verdict for this template arrives by webhook and must land.
  def missing_marketing_opt_out?
    category == "MARKETING" && !opt_out_present?
  end

  def variable_count
    body.scan(/\{\{(\d+)\}\}/).flatten.map(&:to_i).max.to_i
  end

  # Substitute {{n}} placeholders; blank {{1}} falls back to the contact's name.
  def render(values, contact_name)
    body.gsub(/\{\{(\d+)\}\}/) do
      idx = Regexp.last_match(1).to_i - 1
      value = values[idx].to_s
      idx.zero? && value.empty? ? contact_name : value
    end
  end

  private

  # Only while WE are authoring the copy. Meta re-categorising an approved
  # template into MARKETING writes a row these validations reject; as
  # unconditional record-level validations they would then fail EVERY later save —
  # Meta's PAUSED/REJECTED verdict (WebhookProcessJob), a re-sync from Meta
  # (Templates::Import) and the operator's block! all use update!/save. Losing
  # Meta's pause on precisely the templates that earned one is worse than the
  # invalid row; #missing_marketing_opt_out? is what protects recipients.
  def authoring_copy?
    new_record? || will_save_change_to_body? || will_save_change_to_category? ||
      will_save_change_to_footer_text? || will_save_change_to_buttons?
  end

  # Meta writes every word of an authentication template (Templates::Payload)
  # and takes exactly one thing from us: the one-time code, passed as {{1}} on
  # the send and repeated on the OTP button. A body with no code slot therefore
  # yields a template Meta approves and Sandesh can never send — caught here,
  # while the customer is still looking at the form, rather than as a 132000 on
  # the first real passcode.
  def authentication_body_has_code_slot
    return unless category == "AUTHENTICATION" && body.present?
    return if body.match?(/\{\{1\}\}/)

    errors.add(:base, "authentication templates need the one-time code as {{1}} in the body — e.g. “{{1}} is your verification code”")
  end

  def marketing_body_includes_opt_out
    return unless category == "MARKETING" && body.present?
    return if opt_out_present?

    errors.add(:base, "marketing templates need an opt-out — add “Reply STOP to opt out” to the body or footer, or a Stop button")
  end

  def buttons_are_valid
    list = Array(buttons)
    errors.add(:buttons, "can have at most #{MAX_BUTTONS}") if list.size > MAX_BUTTONS
    list.each_with_index do |b, i|
      type = b["type"]
      errors.add(:buttons, "button #{i + 1} has an invalid type") unless BUTTON_TYPES.include?(type)
      errors.add(:buttons, "button #{i + 1} needs a label ≤ #{BUTTON_TEXT_MAX} chars") if b["text"].to_s.strip.empty? || b["text"].to_s.length > BUTTON_TEXT_MAX
      errors.add(:buttons, "button #{i + 1} (URL) needs a link") if type == "url" && b["url"].to_s.strip.empty?
      errors.add(:buttons, "button #{i + 1} (Call) needs a phone number") if type == "phone" && b["phone"].to_s.strip.empty?
    end
  end
end
