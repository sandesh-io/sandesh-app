module Meta
  # Meta app lifecycle callbacks, configured in the Meta app dashboard under
  # Settings → Basic. Both URLs must exist and behave before App Review passes:
  #
  #   Deauthorize            → someone removed the Sandesh app
  #   Data Deletion Request  → someone asked for their data back
  #
  # Unauthenticated by design (Meta cannot hold a Sandesh token). Authenticity
  # is the signed_request HMAC, and it fails closed in every environment
  # including development — unlike the WhatsApp webhook, which must keep working
  # unsigned for mock demos, nothing but Meta ever calls these. No secret
  # configured means no request can be trusted, so none is accepted.
  class CallbacksController < ActionController::API
    STATUS_COPY = {
      "received" => "Received. Your request is recorded and queued for action.",
      "completed" => "Completed. The data linked to your Meta account has been deleted.",
      "unresolved" => "Closed. No Sandesh data was linked to your Meta account."
    }.freeze

    def deauthorize
      payload = verified_payload or return head :bad_request

      record = MetaUserRequest.record_deauthorization!(meta_user_id: payload["user_id"].to_s, payload:)
      # Best effort: the id may name a person Sandesh has never seen, in which
      # case the row stays unlinked and an operator answers it from the console.
      # Either way the receipt is already written — Meta gets its 200.
      Meta::UserRequestResolver.call(record)
      head :ok
    end

    def data_deletion
      payload = verified_payload or return head :bad_request

      request_record = MetaUserRequest.open_deletion!(meta_user_id: payload["user_id"].to_s, payload:)
      Meta::UserRequestResolver.call(request_record)

      # Meta requires exactly this shape: a URL a human can open to see where
      # their request stands, plus the code identifying it.
      render json: {
        url: meta_deletion_status_url(request_record.confirmation_code),
        confirmation_code: request_record.confirmation_code
      }
    end

    # Public status page — the URL handed back above. Reached by a person, not
    # by Meta, so it renders HTML rather than JSON.
    def deletion_status
      record = MetaUserRequest.find_by(kind: "data_deletion", confirmation_code: params[:confirmation_code].to_s)

      unless record
        return render html: status_page(
          heading: "Request not found",
          detail: "No deletion request matches that confirmation code."
        ), status: :not_found
      end

      render html: status_page(
        heading: "Data deletion request",
        detail: STATUS_COPY.fetch(record.status, record.status),
        code: record.confirmation_code,
        received_at: record.created_at,
        completed_at: record.completed_at
      )
    end

    private

    # Every configured app secret, not just one env name: which app signs this
    # callback follows the app the person actually installed, and that can differ
    # from the app the WhatsApp webhook subscription sits on (Meta::Graph.app_secrets).
    # Still fails closed — no secrets configured means the list is empty and
    # nothing verifies.
    def verified_payload
      Meta::Graph.app_secrets.lazy.filter_map { |secret| Meta::SignedRequest.parse(params[:signed_request], secret) }.first
    end

    # Escape every interpolation: the not-found branch is reached with an
    # attacker-chosen code in the path, and a status page is a plausible thing
    # to send someone a link to.
    def status_page(heading:, detail:, code: nil, received_at: nil, completed_at: nil)
      esc = ->(value) { ERB::Util.html_escape(value.to_s) }
      rows = []
      rows << "<p><strong>Confirmation code:</strong> <code>#{esc.call(code)}</code></p>" if code
      rows << "<p><strong>Received:</strong> #{esc.call(received_at.utc.iso8601)}</p>" if received_at
      rows << "<p><strong>Completed:</strong> #{esc.call(completed_at.utc.iso8601)}</p>" if completed_at

      <<~HTML.html_safe
        <!doctype html>
        <html lang="en">
          <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <meta name="robots" content="noindex">
            <title>#{esc.call(heading)} · Sandesh</title>
            <style>
              body { font-family: system-ui, sans-serif; line-height: 1.6; margin: 0;
                     padding: 3rem 1.5rem; color: #1a1a1a; background: #fff; }
              main { max-width: 34rem; margin: 0 auto; }
              h1 { font-size: 1.5rem; margin: 0 0 1rem; }
              code { background: #f4f4f5; padding: 0.15em 0.4em; border-radius: 3px; }
              p { margin: 0 0 0.75rem; }
              .meta { color: #666; font-size: 0.875rem; margin-top: 2rem;
                      border-top: 1px solid #e5e5e5; padding-top: 1rem; }
            </style>
          </head>
          <body>
            <main>
              <h1>#{esc.call(heading)}</h1>
              <p>#{esc.call(detail)}</p>
              #{rows.join("\n      ")}
              <p class="meta">Sandesh · WhatsApp Business Platform</p>
            </main>
          </body>
        </html>
      HTML
    end
  end
end
