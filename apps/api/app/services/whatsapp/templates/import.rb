require "net/http"

module Whatsapp
  module Templates
    # Pulls the WABA's templates from Meta and mirrors them locally, so templates
    # created in WhatsApp Manager (or before Sandesh) become sendable here.
    # Upserts on (workspace_id, name, language) — the unique index that already
    # guards that key. Returns counts for the UI.
    class Import
      PAGE_LIMIT = 100
      MAX_PAGES = 10 # 1000 templates — far beyond any real WABA

      Result = Data.define(:ok, :created, :updated, :skipped, :error)
      class ApiError < StandardError; end

      def self.call(workspace) = new(workspace).call

      def initialize(workspace)
        @workspace = workspace
        @credentials = workspace.credentials
      end

      def call
        if @credentials.waba_id.blank? || @credentials.access_token.blank?
          return Result.new(ok: false, created: 0, updated: 0, skipped: [], error: "No WABA ID / access token configured.")
        end

        created = 0
        updated = 0
        skipped = []

        each_remote_template do |remote|
          status = StatusMap.local_for(remote["status"])
          next skipped << "#{remote['name']}: unrecognised status #{remote['status']}" if status.nil?

          # Built off the model, NOT off @workspace.message_templates: initializing
          # through the association appends the record to its in-memory target, so
          # a remote template that fails our validations (below) stays attached and
          # the association's autosave re-raises it on the NEXT workspace.update! —
          # far from here, as "Message templates is invalid". That is how one
          # opt-out-less marketing template imported from Meta took down the whole
          # of ConnectionSyncJob.
          template = MessageTemplate.find_or_initialize_by(
            workspace: @workspace, name: remote["name"].to_s, language: remote["language"].to_s
          )
          was_new = template.new_record?
          apply(template, remote, status)

          if template.changed?
            if template.save
              was_new ? created += 1 : updated += 1
            else
              # Local validations guard authoring (opt-out line etc.). A remote
              # template that fails them is reported, not silently dropped.
              skipped << "#{remote['name']}: #{template.errors.full_messages.first}"
            end
          end
        end

        Result.new(ok: true, created:, updated:, skipped:, error: nil)
      rescue ApiError => e
        Result.new(ok: false, created: 0, updated: 0, skipped: [], error: e.message)
      rescue Timeout::Error, SystemCallError, OpenSSL::SSL::SSLError => e
        Result.new(ok: false, created: 0, updated: 0, skipped: [], error: "Network error reaching WhatsApp: #{e.class}")
      end

      private

      def each_remote_template
        uri = URI("https://graph.facebook.com/#{@credentials.graph_version}/#{@credentials.waba_id}/message_templates?fields=id,name,status,category,language,components,quality_score&limit=#{PAGE_LIMIT}")

        MAX_PAGES.times do
          json = get(uri)
          Array(json["data"]).each { |remote| yield remote }
          next_page = json.dig("paging", "next")
          break if next_page.blank?

          uri = URI(next_page)
        end
      end

      def get(uri)
        request = Net::HTTP::Get.new(uri)
        request["Authorization"] = "Bearer #{@credentials.access_token}"
        response = Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 20) { |http| http.request(request) }
        json = JSON.parse(response.body) rescue {}
        unless response.is_a?(Net::HTTPSuccess)
          raise ApiError, json.dig("error", "message") || "Meta returned HTTP #{response.code}"
        end

        json
      end

      def apply(template, remote, status)
        components = Array(remote["components"]).index_by { |c| c["type"].to_s.upcase }

        template.meta_template_id = remote["id"].to_s
        template.status = status
        template.category = remote["category"].to_s.presence || template.category || "MARKETING"
        template.body = components.dig("BODY", "text").to_s.presence || template.body
        template.footer_text = components.dig("FOOTER", "text")
        template.quality_rating = remote.dig("quality_score", "score").to_s.upcase.presence || "UNKNOWN"

        if (header = components["HEADER"])
          template.header_type = header["format"].to_s.downcase.presence || "none"
          template.header_text = header["text"]
        end

        buttons = Array(components.dig("BUTTONS", "buttons")).map do |b|
          {
            "type" => Payload::BUTTON_TYPES.key(b["type"].to_s.upcase) || "quick_reply",
            "text" => b["text"].to_s,
            "url" => b["url"],
            "phone" => b["phone_number"]
          }.compact
        end
        template.buttons = buttons

        # Placeholder labels for the campaign builder when Meta is the source.
        if template.variables.blank? && template.variable_count.positive?
          template.variables = Array.new(template.variable_count) { |i| "Variable #{i + 1}" }
        end
      end
    end
  end
end
