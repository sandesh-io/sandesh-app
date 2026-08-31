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
  validate :url_button_variables_are_valid, if: :authoring_copy?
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

  # Meta lets a URL button end in ONE variable and nothing else: the scheme,
  # domain and path are locked at approval and only the tail varies
  # (https://shop.example.com/track/{{1}}). Inside a button that variable is
  # always {{1}} — Meta numbers every component from 1 on its own — so the
  # placeholder cannot say which campaign value feeds it.
  #
  # The convention here: dynamic URL buttons take the value slots AFTER the
  # body's, in button order. Body {{1}} {{2}} plus one dynamic link button means
  # the link suffix is slot 3, and a campaign's variable_values[2] fills it.
  DYNAMIC_URL_SUFFIX = /\{\{1\}\}\z/

  # Placeholders in the BODY only. Meta counts a component's examples against
  # that component's own placeholders, so the BODY example block must never be
  # sized by the whole-template variable_count.
  def body_variable_count
    body.to_s.scan(/\{\{(\d+)\}\}/).flatten.map(&:to_i).max.to_i
  end

  def dynamic_url_button?(button)
    button.is_a?(Hash) && button["type"] == "url" && button["url"].to_s.strip.match?(DYNAMIC_URL_SUFFIX)
  end

  # 1-based value slot feeding the button at `position` in `buttons`, or nil if
  # that button takes no variable. Position rather than the button itself so two
  # identical buttons still resolve to different slots.
  def url_variable_index_at(position)
    list = Array(buttons)
    return nil unless dynamic_url_button?(list[position])

    body_variable_count + list.first(position).count { |b| dynamic_url_button?(b) } + 1
  end

  def variable_count
    body_variable_count + Array(buttons).count { |b| dynamic_url_button?(b) }
  end

  # Labels for the campaign builder when nobody supplied any — used by the
  # create endpoint and by Templates::Import, so a link suffix reads as one
  # rather than as an anonymous "Variable 4".
  def default_variable_labels
    link_slots = Array(buttons).each_with_index.filter_map do |b, i|
      slot = url_variable_index_at(i)
      [ slot, "#{b['text'].presence || 'Link'} suffix" ] if slot
    end.to_h

    Array.new(variable_count) { |i| link_slots[i + 1] || "Variable #{i + 1}" }
  end

  # Link-suffix slots `values` leaves empty, named by their button labels. A
  # blank one has no contact-name fallback the way the body's {{1}} does: it
  # ships a button whose URL dead-ends at the fixed part of the link.
  def blank_link_suffixes(values)
    Array(buttons).each_with_index.filter_map do |b, i|
      slot = url_variable_index_at(i)
      next unless slot && values[slot - 1].to_s.strip.empty?

      b["text"].presence || "link"
    end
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

  # Authoring-only, like the copy validations above: a template Meta hands back
  # through Import or a webhook verdict must still be writable even if its URL
  # is shaped in a way we would refuse to author.
  def url_button_variables_are_valid
    Array(buttons).each_with_index do |b, i|
      next unless b.is_a?(Hash) && b["type"] == "url"

      url = b["url"].to_s.strip
      next if url.empty?

      placeholders = url.scan(/\{\{(\d+)\}\}/).flatten
      next if placeholders.empty?

      if placeholders.size > 1
        errors.add(:buttons, "button #{i + 1} (URL): a link can take only one variable")
      elsif placeholders.first != "1"
        errors.add(:buttons, "button #{i + 1} (URL): the link variable is always {{1}} — WhatsApp numbers each button on its own")
      elsif !url.match?(DYNAMIC_URL_SUFFIX)
        errors.add(:buttons, "button #{i + 1} (URL): {{1}} has to be the very end of the link — WhatsApp locks everything before it at approval")
      elsif !url.delete_suffix("{{1}}").match?(%r{\Ahttps?://[^\s{}]+})
        errors.add(:buttons, "button #{i + 1} (URL) needs the fixed part of the link before {{1}} — e.g. https://shop.example.com/track/{{1}}")
      end
    end
  end
end
