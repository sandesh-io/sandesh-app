module Connections
  # The "Check connection" button in Settings: one live round trip to Meta that
  # both confirms the credentials work and refreshes what the connection card
  # shows.
  #
  # It reads the PHONE NUMBER node rather than the WABA that
  # Whatsapp::ConnectionHealth probes, and deliberately so: this is the check
  # that has to work for a manually configured workspace, which has a token and
  # a phone number id and may have no WABA id at all (docs/GO_LIVE.md). It is
  # also the read whose fields the customer is actually asking about — the
  # display number and verified name they see in WhatsApp.
  #
  # Different endpoint, same verdict. Whether a failure means "the token is
  # finished" or "that call didn't work" is decided by
  # Whatsapp::ConnectionHealth.token_failure?, so the scheduled probe and the
  # button can never disagree about what counts as a connection loss — which
  # they did before this service existed, one keying on error codes and the
  # other on a regex over Meta's message.
  class Verify
    FIELDS = "display_phone_number,verified_name,quality_rating".freeze
    NOT_CONFIGURED = "Not connected — add your WhatsApp credentials first.".freeze

    Result = Data.define(:ok, :detail, :phone, :name, :quality_rating, :token_expired) do
      def ok? = ok
    end

    def self.call(workspace) = new(workspace).call

    def initialize(workspace)
      @workspace = workspace
      @credentials = workspace.credentials
    end

    def call
      return failure(NOT_CONFIGURED) unless @credentials.configured?

      res = Meta::Graph.get(@credentials.phone_number_id, { fields: FIELDS }, token: @credentials.access_token)
      return success(res.body) if res.ok?

      unless Whatsapp::ConnectionHealth.token_failure?(res)
        # Proves nothing about the token: a timeout or a 500 leaves the status
        # exactly where it was rather than sending a working customer back
        # through onboarding.
        return failure(res.error)
      end

      # Workspace-level on purpose, and the one caller Connections::Status has
      # nothing to route: this reads the phone number id Whatsapp::Credentials
      # resolves, which is the primary WABA's or the legacy columns'. It never
      # speaks for a second WABA — the scheduled Whatsapp::ConnectionHealth probe
      # is what covers those, one target per account.
      @workspace.connection_lost!(res.error)
      failure(res.error, token_expired: true)
    end

    private

    def success(body)
      updates = { business_phone_number: body["display_phone_number"] }.compact
      # Only Meta's own vocabulary: an unrecognised value would fail the model
      # validation and turn a successful check into a 500.
      updates[:quality_rating] = body["quality_rating"] if Workspace::QUALITY_RATINGS.include?(body["quality_rating"])
      @workspace.update!(updates) if updates.any?
      # A round trip that worked is proof the connection recovered — this is the
      # button someone presses after reconnecting, so it has to clear the alarm
      # on the WABA row as well as the workspace.
      @workspace.connection_restored!

      Result.new(ok: true, detail: nil, phone: body["display_phone_number"], name: body["verified_name"],
                 quality_rating: body["quality_rating"], token_expired: false)
    end

    def failure(detail, token_expired: false)
      Result.new(ok: false, detail:, phone: nil, name: nil, quality_rating: nil, token_expired:)
    end
  end
end
