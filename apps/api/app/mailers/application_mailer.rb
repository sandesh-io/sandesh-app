class ApplicationMailer < ActionMailer::Base
  default from: ENV.fetch("MAIL_FROM", "Sandesh <no-reply@sandesh.dev>")
  layout "mailer"

  private

  # Web app origin — invite/accept links point at the Next.js app, not this API.
  def web_origin = ENV.fetch("WEB_ORIGIN", "http://localhost:3450").chomp("/")
end
