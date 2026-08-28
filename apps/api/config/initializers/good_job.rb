Rails.application.configure do
  # Test env keeps the :test adapter (have_enqueued_job / perform_enqueued_jobs).
  config.active_job.queue_adapter = Rails.env.test? ? :test : :good_job

  config.good_job = {
    # Dev: run jobs inside the web process — one `bin/dev`, no separate worker.
    # Prod: dedicated worker via `bundle exec good_job start` (see Procfile).
    execution_mode: Rails.env.production? ? :external : :async,
    # Tunable per role: the deployed worker runs lean on a 2 GiB box
    # (apps/api/config/deploy.yml), dev keeps the roomier default.
    max_threads: ENV.fetch("GOOD_JOB_MAX_THREADS", 5).to_i,
    # One shared pool by default (dev, test, CI). Production splits it —
    # semicolons create SEPARATE thread pools, so a queue cannot be starved by
    # a queue in another pool. Without that split a 10k-contact campaign owns
    # every worker thread and the inbox stops moving until it drains:
    # webhooks (inbound messages, receipts, STOP) sit behind the blast.
    # See apps/api/config/deploy.yml for the deployed allocation.
    queues: ENV.fetch("GOOD_JOB_QUEUES", "*"),
    preserve_job_records: true,     # keep history for campaign send auditing
    retry_on_unhandled_error: false,
    on_thread_error: ->(exception) { Rails.error.report(exception) },
    # GoodJob ignores the `cron` block entirely unless this is on (it defaults
    # to false), so without it no scheduled campaign ever leaves `scheduled`.
    # Safe on both roles: in production the web process runs :external and
    # starts no GoodJob threads, so only the worker container schedules.
    enable_cron: true,
    cron: {
      # Launch due scheduled campaigns every minute (minute-level granularity).
      scheduled_campaigns: {
        cron: "* * * * *",
        class: "ScheduledCampaignDispatchJob",
        description: "Dispatch campaigns whose scheduled_at has arrived"
      },
      # Probe every connected workspace's token once a day. Meta publishes no
      # expiry for a business integration system user token and documents no
      # revocation mechanics (docs/TECH_PROVIDER.md), so there is no date to
      # schedule against — the probe IS the expiry signal, and it has to run
      # whether or not the customer is doing anything.
      #
      # Off the hour and early: a token revoked overnight should be flagged
      # before the working day's first campaign, not after it.
      connection_health: {
        cron: "17 4 * * *",
        class: "ConnectionHealthJob",
        description: "Check every connected workspace's WhatsApp token still works"
      },
      # Safety net for template verdicts. The primary signal is the
      # message_template_status_update webhook, but that field has to be ticked
      # in the Meta app's webhook config; unticked, an approved template sits at
      # `pending` here forever and no campaign can select it. Quarter-hourly
      # costs one Graph call per workspace that is actually waiting, and nothing
      # at all when nobody is.
      template_status_reconcile: {
        cron: "*/15 * * * *",
        class: "TemplateStatusReconcileJob",
        description: "Re-read pending templates from Meta in case the status webhook never arrives"
      }
    }
  }
end
