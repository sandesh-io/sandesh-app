require "net/http"

module Whatsapp
  # Pulls the WABA's registered phone numbers from the Graph API and mirrors
  # them as phone_numbers rows, so nobody types a phone_number_id by hand.
  # Read-only against Meta; local rows are upserted by meta id.
  #
  # Gated on the workspace's OWN credential columns, never the ENV fallback:
  # in a shared-ENV install every workspace resolves the same WABA, and letting
  # any of them sync would let the first mover claim (and receive webhooks for)
  # numbers that belong to a different tenant.
  class PhoneNumberSync
    MAX_PAGES = 5 # a WABA holds at most 20 numbers — anything past this is noise

    Result = Data.define(:ok, :synced, :skipped, :error) do
      def ok? = ok
    end

    def self.call(workspace) = new(workspace).call

    def initialize(workspace)
      @workspace = workspace
      @credentials = workspace.credentials
      # The workspace's own assets: the primary WABA row, else the legacy
      # columns it was backfilled from. Deliberately NOT workspace.credentials —
      # that resolves the ENV fallback, and in a shared-ENV install every
      # workspace would sync the same WABA's numbers.
      @waba = workspace.primary_waba
      @own_token = @waba&.access_token.presence || workspace.access_token.presence
      @own_waba_id = @waba&.waba_id.presence || workspace.waba_id.presence
    end

    def call
      unless @own_token.present? && @own_waba_id.present?
        return Result.new(ok: false, synced: 0, skipped: [],
                          error: "Add this workspace's own access token and WABA ID in Settings first.")
      end

      rows = fetch_all
      return rows if rows.is_a?(Result) # network/API error already wrapped

      upsert(rows)
    end

    private

    def fetch_all
      rows = []
      # Field list verified against Meta's phone-number reference on 2026-08-03.
      # Deliberately omits messaging_limit_tier — Meta deprecated it and the
      # replacement name didn't reconfirm; an unknown field name in `fields=`
      # fails the WHOLE request with error 100, taking every number with it.
      url = "https://graph.facebook.com/#{@credentials.graph_version}/#{@own_waba_id}/phone_numbers" \
            "?fields=id,display_phone_number,verified_name,quality_rating,code_verification_status,status,name_status"
      MAX_PAGES.times do
        json = fetch(url)
        return json if json.is_a?(Result)
        # A 200 with no data key is not success — degrading it to "synced: 0"
        # would read as a healthy empty WABA.
        return Result.new(ok: false, synced: 0, skipped: [], error: "Unexpected response from WhatsApp.") unless json.key?("data")

        rows.concat(Array(json["data"]))
        url = json.dig("paging", "next") or break
      end
      rows
    end

    def fetch(url)
      uri = URI(url)
      req = Net::HTTP::Get.new(uri)
      req["Authorization"] = "Bearer #{@own_token}"
      res = Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) { |http| http.request(req) }
      json = JSON.parse(res.body) rescue {}
      return json if res.is_a?(Net::HTTPSuccess)

      Result.new(ok: false, synced: 0, skipped: [],
                 error: json.dig("error", "message") || "HTTP #{res.code}")
    rescue Timeout::Error, SystemCallError, OpenSSL::SSL::SSLError => e
      Result.new(ok: false, synced: 0, skipped: [], error: "Network error reaching WhatsApp: #{e.class}")
    end

    def upsert(rows)
      synced = 0
      skipped = []
      rows.each do |row|
        meta_id = row["id"].to_s.presence or next
        number = @workspace.phone_numbers.find_by(meta_phone_number_id: meta_id)
        # The workspace's own active number may live on the default row with a
        # NULL meta id (ENV-era data): when this WABA number IS the one the
        # workspace's credentials resolve to, adopt that row instead of spawning
        # a duplicate line that would split every thread in two.
        if number.nil? && meta_id == @credentials.phone_number_id.to_s
          default = @workspace.default_phone_number
          number = default if default && default.meta_phone_number_id.nil?
        end
        # A brand-new line lands as `shared` with no assignee — purpose and
        # assignment are local decisions, never inferred from Meta.
        number ||= @workspace.phone_numbers.build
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
      Result.new(ok: true, synced:, skipped:, error: nil)
    end
  end
end
