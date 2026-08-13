# Keys for ActiveRecord encryption (used by Workspace#access_token).
#
# Resolution order:
#   1. Rails credentials (`active_record_encryption` section), the Rails default.
#   2. AR_ENCRYPTION_* environment variables — so a deploy without RAILS_MASTER_KEY
#      still boots and can store per-workspace tokens.
#   3. Neither present: derive stable dev/test-only keys from secret_key_base so
#      mock-mode development works with zero setup. Production with neither
#      configured fails loudly at boot rather than silently writing tokens with
#      keys that vanish on redeploy.
#
# This file only answers "is a key PRESENT". Whether it is the SAME key the
# stored data was written with — the failure with no recovery — is
# `sandesh:encryption:verify`, which runs on web boot from
# bin/docker-entrypoint. Custody and the restore drill: docs/OPERATIONS.md.
Rails.application.configure do
  next if config.active_record.encryption.primary_key.present? # Rails credentials won

  if ENV["AR_ENCRYPTION_PRIMARY_KEY"].present?
    # All three or none. A half-set key set is a configuration error, not a set
    # of defaults: the app boots and keeps working with a blank deterministic
    # key until the first `deterministic: true` attribute is added, which then
    # fails on a box that has been running for months. Presence, not
    # ENV.fetch — a declared-but-empty variable is how this actually arrives
    # (an unset value in a GitHub Actions secret or a .env line with nothing
    # after the `=`), and fetch is satisfied by "".
    incomplete = %w[AR_ENCRYPTION_DETERMINISTIC_KEY AR_ENCRYPTION_KEY_DERIVATION_SALT]
      .reject { |name| ENV[name].present? }
    if incomplete.any?
      raise <<~MSG
        AR_ENCRYPTION_PRIMARY_KEY is set but #{incomplete.to_sentence} #{incomplete.one? ? 'is' : 'are'} blank.
        Active Record encryption needs all three, from the same `bin/rails db:encryption:init` run
        that produced the keys the stored tokens were written with. Mixing sources changes the key.
      MSG
    end

    config.active_record.encryption.primary_key = ENV["AR_ENCRYPTION_PRIMARY_KEY"]
    config.active_record.encryption.deterministic_key = ENV["AR_ENCRYPTION_DETERMINISTIC_KEY"]
    config.active_record.encryption.key_derivation_salt = ENV["AR_ENCRYPTION_KEY_DERIVATION_SALT"]
  elsif Rails.env.production?
    raise <<~MSG
      ActiveRecord encryption keys are not configured.
      Set AR_ENCRYPTION_PRIMARY_KEY, AR_ENCRYPTION_DETERMINISTIC_KEY and
      AR_ENCRYPTION_KEY_DERIVATION_SALT (generate with `bin/rails db:encryption:init`),
      or add an `active_record_encryption` section to Rails credentials.
      Without them, per-workspace WhatsApp tokens cannot be stored safely.
    MSG
  else
    # Dev/test convenience: deterministic per-app keys, no secrets to manage.
    base = Rails.application.secret_key_base
    config.active_record.encryption.primary_key = OpenSSL::Digest::SHA256.hexdigest("#{base}:ar_primary")
    config.active_record.encryption.deterministic_key = OpenSSL::Digest::SHA256.hexdigest("#{base}:ar_deterministic")
    config.active_record.encryption.key_derivation_salt = OpenSSL::Digest::SHA256.hexdigest("#{base}:ar_salt")
  end
end
