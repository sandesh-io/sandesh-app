# Key custody (roadmap 9c). Losing or rotating the AR_ENCRYPTION_* keys makes
# every stored WhatsApp token permanently undecryptable — the one failure here
# with no recovery but re-running Embedded Signup for every customer.
namespace :sandesh do
  namespace :encryption do
    desc "Verify every stored encrypted value decrypts with the keys this process holds (runs on web boot)"
    task verify: :environment do
      if ENV["SANDESH_SKIP_ENCRYPTION_CHECK"].present?
        warn "sandesh:encryption:verify SKIPPED (SANDESH_SKIP_ENCRYPTION_CHECK set)."
        next
      end

      report = Encryption::Audit.call

      if report.ok?
        puts report.summary
        next
      end

      # Deliberately fatal. Called from bin/docker-entrypoint, so this aborts the
      # boot and Kamal keeps the previous container serving on the old keys —
      # which is recoverable. Booting on the wrong keys is not: the app runs,
      # looks healthy, and every write lays down data the old keys cannot read
      # either.
      # Summary inside the abort, not a separate puts: stdout and stderr
      # interleave unpredictably in container logs, and the count is the half
      # someone reads first.
      abort <<~MSG
        #{report.summary}
        #{report.detail.join("\n")}

        The encryption keys this process holds are NOT the keys this data was written with.
        Do not let this container serve traffic and do not write to this database.

        Almost always one of:
          * AR_ENCRYPTION_PRIMARY_KEY / _DETERMINISTIC_KEY / _KEY_DERIVATION_SALT changed
            or came from a different source (.env.production vs GitHub Actions secrets vs
            Rails credentials) — the values must be identical in every home.
          * this database was restored from another environment.

        Restore the original keys and redeploy. Compare without printing them:
          bin/rails sandesh:encryption:fingerprint

        Full drill: docs/OPERATIONS.md, "Key custody".

        If the loss is already accepted and those rows are being abandoned, set
        SANDESH_SKIP_ENCRYPTION_CHECK=1 to boot anyway — every affected customer
        must then reconnect through Embedded Signup.
      MSG
    end

    desc "Print non-reversible fingerprints of the active keys, to compare two homes without exposing either"
    task fingerprint: :environment do
      encryption = Rails.application.config.active_record.encryption
      keys = {
        "SECRET_KEY_BASE" => Rails.application.secret_key_base,
        "AR_ENCRYPTION_PRIMARY_KEY" => ActiveRecord::Encryption.config.primary_key || encryption.primary_key,
        "AR_ENCRYPTION_DETERMINISTIC_KEY" => ActiveRecord::Encryption.config.deterministic_key || encryption.deterministic_key,
        "AR_ENCRYPTION_KEY_DERIVATION_SALT" => ActiveRecord::Encryption.config.key_derivation_salt || encryption.key_derivation_salt
      }

      puts "Fingerprints (first 12 hex of SHA-256 — safe to paste, not reversible):"
      keys.each do |name, value|
        # A key that resolves to nothing is the more urgent finding of the two.
        fingerprint = value.present? ? Digest::SHA256.hexdigest(value.to_s).first(12) : "MISSING"
        puts format("  %-34s %s", name, fingerprint)
      end
      puts "\nSame values in every home means identical fingerprints. Any difference is a data-loss event waiting to happen."
    end
  end
end
