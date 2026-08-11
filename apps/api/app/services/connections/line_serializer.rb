module Connections
  # One WhatsApp line, one shape — wherever it is rendered.
  #
  # Two surfaces show the same line and must never describe it differently: the
  # connection card (Connections::Serializer, read by the onboarding gate, the
  # dashboard and Settings) and the numbers list
  # (V1::PhoneNumbersController#index). Before this they were two hand-written
  # hashes, and the card's was the shorter one — so a line could read "connected"
  # on the dashboard while the numbers list next to it showed it unverified and
  # unable to send.
  #
  # The lifecycle is deliberately three separate facts rather than one status
  # string, because a line really can hold any combination of them:
  #
  #   code_verification_status — Meta's verdict on who owns the number
  #   registered_at            — the Cloud API attachment that lets it SEND
  #   meta_status              — Meta's own view of the number node
  #
  # A number can be verified, mirrored, named and quality-rated and still send
  # nothing at all until it is registered (Whatsapp::NumberVerification). Any UI
  # collapsing these into "connected" would tell the customer their campaign is
  # ready to leave from a line Meta will refuse.
  #
  # Callers add what only they know: thread counts and assignment on the numbers
  # list, nothing on the card.
  module LineSerializer
    def self.call(number, default_line: nil)
      {
        id: number.id,
        label: number.label,
        display_phone_number: number.display_phone_number,
        display_name: number.display_name,
        meta_phone_number_id: number.meta_phone_number_id,
        purpose: number.purpose,
        # The default line mirrors the workspace connection columns and cannot
        # be removed. Callers listing every line already know which id came
        # first and pass it in rather than paying a query per row.
        default_line: default_line.nil? ? number.default_line? : number.id == default_line,

        quality_rating: number.quality_rating,
        meta_status: number.meta_status,

        code_verification_status: number.code_verification_status,
        verification_requested_at: number.verification_requested_at,
        verification_code_method: number.verification_code_method,
        registered_at: number.registered_at,
        # Derived, and kept alongside the timestamp on purpose: "can this line
        # send?" is the question every screen actually branches on, and leaving
        # each of them to re-derive it is how the two surfaces drifted apart in
        # the first place.
        registered: number.registered_at.present?,
        # Retired lines stay listed — they still own threads, and hiding them
        # would hide the customer's own history.
        deactivated_at: number.deactivated_at
      }
    end
  end
end
