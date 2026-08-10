require "net/http"

module Whatsapp
  # Pulls each WABA's registered phone numbers from the Graph API and mirrors
  # them as phone_numbers rows, so nobody types a phone_number_id by hand.
  # Read-only against Meta; local rows are upserted by meta id.
  #
  # Keyed on the WABA, not the workspace. Meta scopes both the number list and
  # the access token to the WABA, so a workspace holding two of them has two
  # lists to read and two tokens to read them with — syncing only the primary
  # would leave the second account's lines invisible, and syncing it on the
  # primary's token would list the wrong account's numbers.
  #
  # Gated on the workspace's OWN credentials, never the ENV fallback: in a
  # shared-ENV install every workspace resolves the same WABA, and letting any
  # of them sync would let the first mover claim (and receive webhooks for)
  # numbers that belong to a different tenant.
  class PhoneNumberSync
    MAX_PAGES = 5 # a WABA holds at most 20 numbers — anything past this is noise
    NOT_CONFIGURED = "Add this workspace's own access token and WABA ID in Settings first.".freeze

    Result = Data.define(:ok, :synced, :skipped, :error) do
      def ok? = ok
    end

    # One account to read: which WABA row it belongs to (nil for a workspace
    # that predates the asset graph), Meta's id for it, and the token that can
    # read it.
    Target = Data.define(:waba, :waba_id, :token)

    def self.call(workspace) = new(workspace).call

    def initialize(workspace)
      @workspace = workspace
      @credentials = workspace.credentials
    end

    def call
      targets, unreadable = resolve_targets
      return Result.new(ok: false, synced: 0, skipped: [], error: NOT_CONFIGURED) if targets.empty? && unreadable.empty?

      synced = 0
      skipped = unreadable
      errors = []

      # Each account is isolated from the others, same posture as
      # ConnectionSyncJob: one WABA with a dead token must not cost the customer
      # the numbers that DID sync.
      targets.each do |target|
        rows = fetch_all(target)
        if rows.is_a?(Result)
          # Name the account only when there is more than one — with a single
          # WABA the id is noise in front of Meta's own message.
          errors << (targets.length > 1 ? "WABA #{target.waba_id}: #{rows.error}" : rows.error)
          next
        end

        counted, problems = upsert(rows, target)
        synced += counted
        skipped.concat(problems)
      end

      # Every account failed — there is nothing to report but the failure.
      # A partial failure is folded into `skipped` instead, so a dead second
      # WABA is visible without discarding the primary's successful sync.
      return Result.new(ok: false, synced: 0, skipped: [], error: errors.join(" · ")) if targets.any? && errors.length == targets.length

      Result.new(ok: true, synced:, skipped: skipped + errors, error: nil)
    end

    private

    # Returns [readable targets, complaints about the ones that aren't].
    # A WABA we can't read is never silently dropped — an invisible account is
    # indistinguishable from an account with no numbers.
    def resolve_targets
      rows = @workspace.wabas.to_a
      return [ [ legacy_target ].compact, [] ] if rows.empty?

      targets = []
      unreadable = []
      rows.each do |waba|
        target = target_for(waba)
        if target
          targets << target
        else
          unreadable << "WABA #{waba.waba_id.presence || waba.id}: no access token stored — reconnect this account."
        end
      end
      [ targets, unreadable ]
    end

    # Same two fail-closed cut-offs as Whatsapp::Credentials: only the PRIMARY
    # WABA may fall back to the legacy workspace columns, because those columns
    # hold the primary's token (that is where the backfill came from). A second
    # WABA falling back would list the FIRST account's numbers and then claim
    # them as its own lines.
    def target_for(waba)
      token = waba.access_token.presence
      token ||= @workspace.access_token.presence if waba.primary?
      waba_id = waba.waba_id.presence
      waba_id ||= @workspace.waba_id.presence if waba.primary?
      return nil if token.blank? || waba_id.blank?

      Target.new(waba:, waba_id:, token:)
    end

    # A workspace that connected before the asset graph existed has no WABA row
    # at all. Its legacy columns still describe one real account.
    def legacy_target
      token = @workspace.access_token.presence
      waba_id = @workspace.waba_id.presence
      return nil if token.blank? || waba_id.blank?

      Target.new(waba: nil, waba_id:, token:)
    end

    # The account whose numbers the workspace's own credentials point at — the
    # only one where an ENV-era default row can legitimately be adopted rather
    # than duplicated.
    def primary_target?(target) = target.waba.nil? || target.waba.primary?

    def fetch_all(target)
      rows = []
      # Field list verified against Meta's phone-number reference on 2026-08-03.
      # Deliberately omits messaging_limit_tier — Meta deprecated it and the
      # replacement name didn't reconfirm; an unknown field name in `fields=`
      # fails the WHOLE request with error 100, taking every number with it.
      url = "https://graph.facebook.com/#{@credentials.graph_version}/#{target.waba_id}/phone_numbers" \
            "?fields=id,display_phone_number,verified_name,quality_rating,code_verification_status,status,name_status"
      MAX_PAGES.times do
        json = fetch(url, target.token)
        return json if json.is_a?(Result)
        # A 200 with no data key is not success — degrading it to "synced: 0"
        # would read as a healthy empty WABA.
        return Result.new(ok: false, synced: 0, skipped: [], error: "Unexpected response from WhatsApp.") unless json.key?("data")

        rows.concat(Array(json["data"]))
        url = json.dig("paging", "next") or break
      end
      rows
    end

    def fetch(url, token)
      uri = URI(url)
      req = Net::HTTP::Get.new(uri)
      req["Authorization"] = "Bearer #{token}"
      res = Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) { |http| http.request(req) }
      json = JSON.parse(res.body) rescue {}
      return json if res.is_a?(Net::HTTPSuccess)

      Result.new(ok: false, synced: 0, skipped: [],
                 error: json.dig("error", "message") || "HTTP #{res.code}")
    rescue Timeout::Error, SystemCallError, OpenSSL::SSL::SSLError => e
      Result.new(ok: false, synced: 0, skipped: [], error: "Network error reaching WhatsApp: #{e.class}")
    end

    def upsert(rows, target)
      synced = 0
      skipped = []
      rows.each do |row|
        meta_id = row["id"].to_s.presence or next
        number = @workspace.phone_numbers.find_by(meta_phone_number_id: meta_id)
        # The workspace's own active number may live on the default row with a
        # NULL meta id (ENV-era data): when this WABA number IS the one the
        # workspace's credentials resolve to, adopt that row instead of spawning
        # a duplicate line that would split every thread in two.
        if number.nil? && primary_target?(target) && meta_id == @credentials.phone_number_id.to_s
          default = @workspace.default_phone_number
          number = default if default && default.meta_phone_number_id.nil?
        end
        # A brand-new line lands as `shared` with no assignee — purpose and
        # assignment are local decisions, never inferred from Meta.
        number ||= @workspace.phone_numbers.build
        # Pin the line to the account it was actually read from. PhoneNumber's
        # before_validation only defaults waba_id to the PRIMARY WABA, so
        # leaving it unset would hang a second account's line off the first —
        # and every send on it would then resolve the wrong token.
        number.waba = target.waba if target.waba
        number.meta_phone_number_id = meta_id
        number.display_phone_number = row["display_phone_number"].presence || number.display_phone_number
        number.display_name ||= row["verified_name"].presence
        number.quality_rating = row["quality_rating"].presence
        number.code_verification_status = row["code_verification_status"].presence
        number.name_status = row["name_status"].presence
        # Meta's own status for the line (CONNECTED / PENDING / …). A number
        # that isn't CONNECTED can't send or receive, however healthy the rest
        # of the connection looks.
        number.meta_status = row["status"].presence
        begin
          if number.save
            synced += 1
          else
            # e.g. the meta id is already claimed by another workspace — never
            # steal a line across tenants; report it instead.
            skipped << "#{row['display_phone_number'] || meta_id}: #{number.errors.full_messages.to_sentence}"
          end
        rescue ActiveRecord::RecordNotUnique
          # Concurrent sync / racing manual create: the other write stands.
          skipped << "#{row['display_phone_number'] || meta_id}: already connected"
        end
      end
      [ synced, skipped ]
    end
  end
end
