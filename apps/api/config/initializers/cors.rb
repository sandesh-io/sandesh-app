# The API answers on its own subdomain, so every browser call is cross-origin —
# CORS is load-bearing here, not decorative.
#
# WEB_ORIGIN is the canonical web app origin and stays a SINGLE value: mailers
# parse it as one URL to build invite and password links (mail.rb,
# ApplicationMailer#web_origin). Extra browser origins that may call the API —
# a developer pointing a local Next.js at the deployed backend, a preview
# deploy — go in CORS_EXTRA_ORIGINS, comma-separated.
#
# Each entry must be a full origin (scheme, host, non-default port, no trailing
# slash): Rack::Cors compares the browser's Origin header verbatim. Never widen
# this to "*" — these requests carry the bearer token.
CORS_ORIGINS = [
  ENV.fetch("WEB_ORIGIN", "http://localhost:3450"),
  *ENV.fetch("CORS_EXTRA_ORIGINS", "").split(",")
].map { |origin| origin.strip.chomp("/") }.reject(&:empty?).uniq

Rails.application.config.middleware.insert_before 0, Rack::Cors do
  allow do
    origins(*CORS_ORIGINS)
    resource "*", headers: :any, methods: %i[get post patch put delete options head]
  end
end
