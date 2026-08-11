require_relative "boot"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
# require "active_storage/engine"
require "action_controller/railtie"
require "action_mailer/railtie"
# require "action_mailbox/engine"
# require "action_text/engine"
require "action_view/railtie"
require "action_cable/engine"
# require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Api
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    # Only loads a smaller set of middleware suitable for API only apps.
    # Middleware like session, flash, cookies can be added back manually.
    # Skip views, helpers and assets when generating a new resource.
    config.api_only = true

    # Action Cable (realtime inbox, docs/REALTIME.md).
    #
    # kamal-proxy strips the /api prefix, so the browser connects to
    # wss://API_HOST/api/cable and Rails sees /cable.
    config.action_cable.mount_path = "/cable"

    # The browser does NOT apply CORS to a WebSocket handshake — no preflight,
    # no Origin enforcement — so Rack::Cors (cors.rb) protects exactly nothing
    # here. Cable's own origin allowlist is the only check, and it has to name
    # exactly the origins CORS allows, or a browser that can call the API is
    # refused a socket. Same two variables, same rules: full origins, exact
    # match on scheme, host and port.
    config.action_cable.allowed_request_origins = [
      ENV.fetch("WEB_ORIGIN", "http://localhost:3450"),
      *ENV.fetch("CORS_EXTRA_ORIGINS", "").split(",")
    ].map { |origin| origin.strip.chomp("/") }.reject(&:empty?).uniq

    # Channel callbacks run on Cable's own thread pool, not Puma's. Sized here
    # because it is a per-role memory cost on a 2 GiB box, and because
    # database.yml adds it to the Active Record pool.
    config.action_cable.worker_pool_size = ENV.fetch("CABLE_WORKER_POOL", 4).to_i

    # Lean generators: RSpec owns testing; factories over fixtures.
    config.generators do |g|
      g.test_framework :rspec, request_specs: true, view_specs: false, helper_specs: false, routing_specs: false
      g.fixture_replacement :factory_bot, dir: "spec/factories"
      g.helper false
      g.assets false
    end
  end
end
