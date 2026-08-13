module Whatsapp
  # Meta's own ownership check for a phone number: Sandesh asks Meta to send the
  # number an OTP, the customer types it back, Meta confirms they control the
  # line. Embedded Signup does this for the FIRST number; every number added
  # afterwards comes through here.
  #
  # Three steps, strictly ordered, and the last one is the one people miss:
  #
  #   request_code → verify_code → register
  #
  # A number can be verified at Meta, mirrored into phone_numbers, carry a
  # display number and a quality rating — and still send nothing at all until
  # Whatsapp::NumberRegistration succeeds. Verification proves ownership;
  # registration is what attaches the line to the Cloud API. This service chains
  # the third step onto the second so no caller can stop one short and hand the
  # customer a line the UI calls verified and Meta refuses to send from.
  #
  # Endpoint shapes verified against Meta's live phone-number reference on
  # 2026-08-07: POST /{phone-number-id}/request_code takes `code_method` and
  # `language`; POST /{phone-number-id}/verify_code takes `code`.
  class NumberVerification
    CODE_METHODS = %w[SMS VOICE].freeze
    # Meta wants a locale, not a language tag. Anything it doesn't recognise
    # fails the request with its own message, which is the copy the customer
    # sees — we don't second-guess the list here.
    DEFAULT_LANGUAGE = "en_US"

    # Simulated workspaces have no number at Meta to text, so the mock accepts
    # exactly one code. A mock that took ANY code would let the UI's happy path
    # pass while the real "wrong code" branch went untested until a customer hit
    # it. Same posture as Whatsapp::MockClient: same code paths, no network.
    MOCK_CODE = "123456"

    Result = Data.define(:ok, :error, :simulated) do
      def ok? = ok
    end

    class << self
      def request_code(phone_number, code_method:, language: nil)
        new(phone_number).request_code(code_method:, language:)
      end

      def verify_code(phone_number, code:) = new(phone_number).verify_code(code)
    end

    def initialize(phone_number)
      @phone_number = phone_number
      @workspace = phone_number.workspace
    end

    def request_code(code_method:, language: nil)
      method = code_method.to_s.strip.upcase
      return failure("Choose SMS or voice call for the verification code.") unless CODE_METHODS.include?(method)

      guard = preflight
      return guard if guard
      return simulate_request(method) if simulated?

      res = Meta::Graph.post("#{meta_id}/request_code",
                             { code_method: method, language: language.presence || DEFAULT_LANGUAGE },
                             token:)
      return failure(res.error) unless res.ok?

      stamp_request(method)
      Result.new(ok: true, error: nil, simulated: false)
    end

    def verify_code(code)
      digits = code.to_s.strip
      return failure("Enter the verification code Meta sent to this number.") if digits.blank?
      # Strict ordering, enforced here rather than left to Meta: without a
      # request there is no code in flight, and Meta's error for that case reads
      # like a wrong code — which sends the customer hunting for a text that was
      # never sent.
      return failure("Request a verification code for this number first.") if @phone_number.verification_requested_at.nil?

      guard = preflight
      return guard if guard

      if simulated?
        return failure("That code doesn't match. This is a simulated connection — the code is #{MOCK_CODE}.") unless digits == MOCK_CODE

        mark_verified
        return register
      end

      res = Meta::Graph.post("#{meta_id}/verify_code", { code: digits }, token:)
      return failure(res.error) unless res.ok?

      mark_verified
      # Verified but unregistered is the trap this whole service exists to close.
      # Its failure is returned as the step's failure, so the caller can never
      # report success over a line that cannot send.
      register
    end

    private

    def meta_id = @phone_number.meta_phone_number_id.presence

    # Meta scopes the token to the WABA, and request_code/verify_code are calls
    # against the number node under that WABA — so the line's own token, never
    # the primary's.
    def credentials = Credentials.for(@workspace, phone_number: @phone_number)
    def token = credentials.access_token

    # Mock and live take the same two-step path; only the transport differs, so
    # nothing above this line branches on mode (docs/CLAUDE.md rule 6).
    #
    # Asked per LINE: a line on a second WABA verifies against Meta on its own
    # token. Asked of the workspace, the moment the primary token went away that
    # real line started accepting MOCK_CODE — a code Meta never sent — and the
    # customer's number was marked VERIFIED and registered without one call.
    def simulated? = !@phone_number.live?

    # A line with no Meta id can't be verified in either mode — there is nothing
    # to name in the request, simulated or not. The token guard is live-only:
    # the simulation never opens a socket.
    def preflight
      return failure("This line has no Meta phone number ID yet.") if meta_id.nil?
      return failure("No access token for this line.") if !simulated? && token.blank?

      nil
    end

    def simulate_request(method)
      stamp_request(method)
      Result.new(ok: true, error: nil, simulated: true)
    end

    def stamp_request(method)
      @phone_number.update!(verification_requested_at: Time.current, verification_code_method: method)
    end

    # Meta's own `code_verification_status` on the number node will say the same
    # thing at the next PhoneNumberSync. Written now so the settings card stops
    # claiming "not verified" the moment the customer succeeds, rather than at
    # whenever someone next presses Sync.
    def mark_verified
      @phone_number.update!(code_verification_status: "VERIFIED")
    end

    def register
      result = NumberRegistration.call(@phone_number)
      return failure(result.error) unless result.ok?

      Result.new(ok: true, error: nil, simulated: simulated?)
    end

    def failure(message) = Result.new(ok: false, error: message.presence || "WhatsApp rejected the request.", simulated: simulated?)
  end
end
