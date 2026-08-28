# Operator tasks for the credential Meta scopes to a WABA — the access token.
#
# Embedded Signup installs tokens on its own and is the normal path. These exist
# for the case it can't reach: a token that has already died, on a box where
# nobody can open a browser. That happens for one recurring reason — the
# temporary token from App Dashboard → WhatsApp → API Setup expires within 24h,
# at a flat wall-clock boundary, and pasting it into a connection makes every
# Graph call start failing overnight with error 190 subcode 463. The replacement
# is a System User token from Business Manager, which does not expire.
namespace :whatsapp do
  def resolve_waba!(waba_id)
    waba_id = waba_id.to_s.presence or abort "Usage: rake <task>[<waba_id>]"
    waba = Waba.find_by(waba_id: waba_id) or abort "No WABA row with waba_id=#{waba_id}."
    abort "#{waba_id} is a simulated WABA." if waba.simulated?
    abort "#{waba_id} has no usable access token — install one with whatsapp:tokens:set first." if waba.resolved_access_token.blank?

    waba
  end

  # A System User token carries no expiry. Anything with one will die the same
  # way the token it replaced did, so say so now rather than at 00:00 on some
  # future morning.
  def warn_if_expiring(token)
    return unless Meta::Graph.configured?

    res = Meta::Graph.get("debug_token", { input_token: token }, token: Meta::Graph.app_token)
    return unless res.ok?

    expires_at = res.body.dig("data", "expires_at").to_i
    type = res.body.dig("data", "type")
    if expires_at.zero?
      puts "Token does not expire (type=#{type})."
    else
      puts "WARNING: this token EXPIRES at #{Time.at(expires_at).utc.iso8601} (type=#{type}). " \
           "Replace it with a System User token from Business Manager or it will fail then."
    end
  end

  # Every webhook field WebhookProcessJob can act on. Derived from the job's own
  # constants rather than restated here: a field added to the job and not to the
  # Meta app is a handler Meta never calls.
  def required_webhook_fields
    [ "messages" ] + WebhookProcessJob::ACCOUNT_FIELDS + WebhookProcessJob::TEMPLATE_FIELDS
  end

  # The version to LIST subscriptions at — deliberately not Meta::Graph.version.
  # /{app-id}/subscriptions returns only the webhook fields that existed in the
  # version you ask at. Asked at the send version (v25.0) it omits every field
  # Meta introduced later, and this task then reports a correctly ticked field
  # as MISSING: business_capability_update and template_category_update are both
  # v26.0 and vanish from a v25.0 read. Bump when a newer field joins
  # WebhookProcessJob.
  def subscription_read_version
    newest = [ Meta::Graph.version, "v26.0" ].max_by { |v| v.delete_prefix("v").split(".").map(&:to_i) }
    newest
  end

  namespace :tokens do
    desc "Probe every real WABA's stored token against Meta and print the verdict"
    task check: :environment do
      workspaces = Workspace.where(force_mock: false, suspended_at: nil).order(:id)
      abort "No live workspaces to check." if workspaces.none?

      any = false
      workspaces.each do |workspace|
        result = Whatsapp::ConnectionHealth.call(workspace)
        next if result.checks.empty?

        any = true
        result.checks.each do |check|
          puts format("workspace=%-4d waba=%-20s %-8s %s",
                      workspace.id, check.waba_id, check.status, check.error.to_s)
        end
      end

      puts "No workspace had a real WABA with a stored token." unless any
    end

    desc "Install an access token on a WABA: WHATSAPP_ACCESS_TOKEN=... rake whatsapp:tokens:set[<waba_id>]"
    task :set, %i[waba_id] => :environment do |_t, args|
      waba_id = args[:waba_id].to_s.presence
      token = ENV["WHATSAPP_ACCESS_TOKEN"].to_s.presence
      # Never as a rake argument: that lands in shell history and in the process
      # table, and this value can send messages as the customer's business.
      abort "Usage: WHATSAPP_ACCESS_TOKEN=... rake whatsapp:tokens:set[<waba_id>]" if waba_id.blank? || token.blank?

      waba = Waba.find_by(waba_id: waba_id)
      abort "No WABA row with waba_id=#{waba_id}." unless waba
      abort "#{waba_id} is a simulated WABA — there is nothing at Meta to authenticate." if waba.simulated?

      # Verify BEFORE writing. Storing a token that doesn't work would overwrite
      # the record of which token was last known good and leave the connection
      # reading "connected" while every send fails.
      reach = Meta::Graph.get(waba_id, { fields: "id,name" }, token: token)
      abort "Meta rejected that token for #{waba_id}: #{reach.error}" unless reach.ok?

      waba.update!(access_token: token, token_source: "manual",
                   connection_status: "connected", connection_error: nil,
                   token_verified_at: Time.current)

      # The legacy workspace columns are still authoritative for the primary WABA
      # (CLAUDE.md, asset-graph step 3 is not done), so a token written only to
      # the row would be shadowed by the dead one beside it.
      if waba.primary?
        waba.workspace.update!(access_token: token, token_source: "manual",
                               connection_status: "connected", connection_error: nil,
                               token_verified_at: Time.current, force_mock: false)
      end

      puts "Installed on #{waba_id} (#{reach.body['name']}), workspace=#{waba.workspace_id}#{waba.primary? ? ', primary — legacy columns updated' : ''}."
      warn_if_expiring(token)
    end
  end

  # Which Meta app Meta delivers this WABA's webhooks to — and therefore which
  # app secret signs them. Independent of META_APP_ID: a WABA subscribed under an
  # older app keeps sending signatures that only that app's secret verifies,
  # which reads at this end as Meta having gone quiet.
  namespace :webhooks do
    desc "Show which apps are subscribed to a WABA's webhooks: rake whatsapp:webhooks:status[<waba_id>]"
    task :status, %i[waba_id] => :environment do |_t, args|
      waba = resolve_waba!(args[:waba_id])
      res = Meta::Graph.get("#{waba.waba_id}/subscribed_apps", {}, token: waba.resolved_access_token)
      abort "Meta refused the read: #{res.error}" unless res.ok?

      apps = Array(res.body["data"])
      puts "No app is subscribed — Meta is delivering nothing for this WABA." if apps.empty?
      apps.each do |entry|
        app = entry["whatsapp_business_api_data"] || {}
        current = app["id"].to_s == Meta::Graph.app_id.to_s ? "  <- META_APP_ID" : ""
        puts "app_id=#{app['id']} name=#{app['name']}#{current}"
      end
    end

    # Which FIELDS the app asks Meta to deliver. Separate question from
    # `status`, and the one that fails silently: a WABA can be correctly
    # subscribed to an app that is itself subscribed to nothing useful. Meta
    # sends no error for an unticked field — it just never calls. That is how a
    # submitted template stays `pending` while Meta shows it APPROVED.
    desc "Show which webhook fields this Meta app is subscribed to: rake whatsapp:webhooks:fields"
    task fields: :environment do
      abort "META_APP_ID / app secret not configured — nothing to read." unless Meta::Graph.configured?

      res = Meta::Graph.get("#{Meta::Graph.app_id}/subscriptions", {},
                            token: Meta::Graph.app_token, version: subscription_read_version)
      abort "Meta refused the read: #{res.error}" unless res.ok?

      entry = Array(res.body["data"]).find { |sub| sub["object"].to_s == "whatsapp_business_account" }
      if entry.nil?
        abort "App #{Meta::Graph.app_id} has no whatsapp_business_account webhook subscription at all — " \
              "set the callback URL in App Dashboard -> WhatsApp -> Configuration first."
      end

      subscribed = Array(entry["fields"]).map { |f| f["name"].to_s }.sort
      puts "app_id=#{Meta::Graph.app_id} callback_url=#{entry['callback_url']} active=#{entry['active']} read_at=#{subscription_read_version}"
      puts "subscribed: #{subscribed.join(', ').presence || '(none)'}"

      missing = required_webhook_fields - subscribed
      if missing.empty?
        puts "OK — every field Sandesh processes is subscribed."
      else
        puts "MISSING: #{missing.join(', ')}"
        puts "Tick them in App Dashboard -> WhatsApp -> Configuration -> Webhook fields. " \
             "Meta delivers nothing for an unticked field and reports no error, so whatever depends on it " \
             "silently stops: without message_template_status_update a submitted template stays 'pending' " \
             "here even after Meta approves it (TemplateStatusReconcileJob is the fallback, not the fix)."
      end
    end

    desc "Subscribe THIS app (META_APP_ID) to a WABA's webhooks: rake whatsapp:webhooks:subscribe[<waba_id>]"
    task :subscribe, %i[waba_id] => :environment do |_t, args|
      waba = resolve_waba!(args[:waba_id])
      abort "META_APP_ID / app secret not configured — nothing to subscribe." unless Meta::Graph.configured?

      # The token, not the app token: Meta reads which app to subscribe off the
      # token's own app, so this subscribes whichever app issued it.
      res = Meta::Graph.post("#{waba.waba_id}/subscribed_apps", {}, token: waba.resolved_access_token)
      abort "Meta refused the subscription: #{res.error}" unless res.ok?

      waba.update!(subscribed_at: Time.current)
      puts "Subscribed. Meta now signs this WABA's webhooks with the app that issued its token — " \
           "confirm with rake whatsapp:webhooks:status[#{waba.waba_id}]."
    end
  end
end
