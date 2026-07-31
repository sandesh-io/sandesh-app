# `live?` is derived from credential resolution, which reads WHATSAPP_* env vars
# as a fallback — so a developer's `.env` (loaded by dotenv in test) could flip
# every test workspace live. Scrub once; specs that need env credentials opt in
# via `with_env`.
WHATSAPP_ENV_KEYS = %w[
  WHATSAPP_ACCESS_TOKEN WHATSAPP_TOKEN WHATSAPP_PHONE_NUMBER_ID
  WHATSAPP_WABA_ID WHATSAPP_APP_SECRET WHATSAPP_VERIFY_TOKEN
  WHATSAPP_ENV_WORKSPACE_ID
].freeze

WHATSAPP_ENV_KEYS.each { |k| ENV.delete(k) }

module EnvHelpers
  # Sets env vars for the duration of the block, restoring previous values after.
  def with_env(vars)
    previous = vars.keys.to_h { |k| [ k, ENV[k] ] }
    vars.each { |k, v| ENV[k] = v }
    yield
  ensure
    previous.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end
end

RSpec.configure do |config|
  config.include EnvHelpers
end
