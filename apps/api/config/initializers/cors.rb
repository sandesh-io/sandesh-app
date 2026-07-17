# Web app (Next.js on :3450) talks to this API in development.
Rails.application.config.middleware.insert_before 0, Rack::Cors do
  allow do
    origins ENV.fetch("WEB_ORIGIN", "http://localhost:3450")
    resource "*", headers: :any, methods: %i[get post patch put delete options head]
  end
end
