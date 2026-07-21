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
Rails.application.configure do
  next if config.active_record.encryption.primary_key.present? # Rails credentials won

  if ENV["AR_ENCRYPTION_PRIMARY_KEY"].present?
    config.active_record.encryption.primary_key = ENV["AR_ENCRYPTION_PRIMARY_KEY"]
    config.active_record.encryption.deterministic_key = ENV["AR_ENCRYPTION_DETERMINISTIC_KEY"]
    config.active_record.encryption.key_derivation_salt = ENV.fetch("AR_ENCRYPTION_KEY_DERIVATION_SALT")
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
