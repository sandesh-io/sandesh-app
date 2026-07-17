Rails.application.configure do
  # Test env keeps the :test adapter (have_enqueued_job / perform_enqueued_jobs).
  config.active_job.queue_adapter = Rails.env.test? ? :test : :good_job

  config.good_job = {
    # Dev: run jobs inside the web process — one `bin/dev`, no separate worker.
    # Prod: dedicated worker via `bundle exec good_job start` (see Procfile).
    execution_mode: Rails.env.production? ? :external : :async,
    max_threads: 5,
    preserve_job_records: true,     # keep history for campaign send auditing
    retry_on_unhandled_error: false,
    on_thread_error: ->(exception) { Rails.error.report(exception) },
    cron: {
      # Launch due scheduled campaigns every minute (minute-level granularity).
      scheduled_campaigns: {
        cron: "* * * * *",
        class: "ScheduledCampaignDispatchJob",
        description: "Dispatch campaigns whose scheduled_at has arrived"
      }
    }
  }
end
