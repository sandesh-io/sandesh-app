# Phase 3: the number lifecycle Embedded Signup does NOT cover. Signup verifies
# the first number; every number added after it goes through Meta's own OTP
# flow — request_code → verify_code → register — and this is where that flow's
# state lives between the two requests.
#
# Endpoint shapes verified against Meta's live phone-number reference on
# 2026-08-07: POST /{phone-number-id}/request_code takes code_method + language,
# POST /{phone-number-id}/verify_code takes code.
class AddNumberVerificationState < ActiveRecord::Migration[8.1]
  def change
    # When Meta last sent this line an OTP. Drives the "code sent, resend in…"
    # state and, more importantly, tells the difference between a line nobody
    # started verifying and one whose code is sitting unused in someone's SMS
    # inbox — the two look identical from code_verification_status alone.
    add_column :phone_numbers, :verification_requested_at, :datetime
    # How Meta delivered it. Kept because the retry copy has to say the right
    # thing ("check your texts" vs "answer the call"), and because a landline
    # can only ever take VOICE.
    add_column :phone_numbers, :verification_code_method, :string

    # Enum as a string column plus a CHECK, same discipline as purpose. NULL is
    # the normal state (no code ever requested), so the constraint has to admit
    # it explicitly.
    add_check_constraint :phone_numbers,
                         "verification_code_method IS NULL OR verification_code_method IN ('SMS', 'VOICE')",
                         name: "phone_numbers_verification_code_method_check"
  end
end
