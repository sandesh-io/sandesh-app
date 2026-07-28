# Outbound email. Same shape as Whatsapp::Credentials: ENV resolves or we fall back
# to a faithful local simulation — callers never branch on which one is active.
#
#   SMTP_ADDRESS  SMTP_PORT  SMTP_USERNAME  SMTP_PASSWORD  SMTP_DOMAIN  MAIL_FROM
#
# All of address/username/password present => real SMTP delivery in every environment.
# Otherwise: :test in test, :file (tmp/mails) in development so you can read what
# would have gone out, and a loud log line in production.
Rails.application.configure do
  smtp = {
    address: ENV["SMTP_ADDRESS"],
    port: ENV.fetch("SMTP_PORT", 587).to_i,
    user_name: ENV["SMTP_USERNAME"],
    password: ENV["SMTP_PASSWORD"],
    domain: ENV["SMTP_DOMAIN"].presence || URI.parse(ENV.fetch("WEB_ORIGIN", "http://localhost:3450")).host,
    authentication: :plain,
    enable_starttls_auto: true
  }
  configured = smtp[:address].present? && smtp[:user_name].present? && smtp[:password].present?

  if configured && !Rails.env.test?
    config.action_mailer.delivery_method = :smtp
    config.action_mailer.smtp_settings = smtp
    # Surface failures — deliveries run in GoodJob, so a raise means a retry, not a 500.
    config.action_mailer.raise_delivery_errors = true
  elsif Rails.env.test?
    config.action_mailer.delivery_method = :test
  elsif Rails.env.development?
    config.action_mailer.delivery_method = :file
    config.action_mailer.file_settings = { location: Rails.root.join("tmp/mails") }
    config.action_mailer.raise_delivery_errors = false
  else
    config.action_mailer.delivery_method = :smtp
    config.action_mailer.smtp_settings = smtp
    config.action_mailer.raise_delivery_errors = true
    Rails.logger.warn("[mail] SMTP_* not configured — invitation emails will fail to deliver")
  end

  config.action_mailer.perform_deliveries = true
  config.action_mailer.deliver_later_queue_name = "mailers"

  web = URI.parse(ENV.fetch("WEB_ORIGIN", "http://localhost:3450"))
  config.action_mailer.default_url_options = {
    host: web.host, port: web.port, protocol: web.scheme
  }.compact
end
