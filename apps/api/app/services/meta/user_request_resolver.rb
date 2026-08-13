module Meta
  # Attaches a lifecycle callback (deauthorize / data deletion) to the workspace
  # it belongs to, and applies what a deauthorization means: the customer removed
  # Sandesh from their Meta account, so the connection is gone.
  #
  # Runs twice in a row's life, because the two ids can arrive in either order:
  # once when the callback lands (the workspace may already be connected), and
  # again after an Embedded Signup run records a new `meta_system_user_id` (the
  # callback may have arrived first). Draining the backlog is what makes the
  # second case work — otherwise a request received minutes before a connect
  # would sit unlinked forever.
  #
  # Whether the ids ever match is Meta's business, not ours (see
  # MetaUserRequest.workspace_for). Everything here is a no-op when they don't,
  # which is why the operator console exists.
  class UserRequestResolver
    LOST_COPY = "Sandesh was removed from your Meta account, so WhatsApp is disconnected. " \
                "Reconnect WhatsApp in Settings to start sending again.".freeze

    def self.call(record) = new(record).call

    # Every unlinked callback that now resolves — called after a connection is
    # recorded, when a previously unknown Meta user id becomes known.
    def self.drain
      MetaUserRequest.unlinked.recent_first.count { |record| call(record) }
    end

    def initialize(record)
      @record = record
    end

    # true when this call attached a workspace; false when nothing matched.
    def call
      return false if @record.workspace_id.present?

      workspace = MetaUserRequest.workspace_for(@record.meta_user_id) or return false

      @record.update!(workspace: workspace)
      apply_deauthorization(workspace) if @record.kind == "deauthorize"
      true
    end

    private

    # A removed app is a dead token by definition — this is the one signal that
    # says so before a send fails. Narrow on purpose: a workspace that already
    # knows it's disconnected must not be dragged back to "connection lost", and
    # one that never connected has nothing to lose.
    def apply_deauthorization(workspace)
      return unless %w[connected connection_lost connecting].include?(workspace.connection_status)
      return if superseded?(workspace)

      already_lost = workspace.connection_status == "connection_lost"
      workspace.connection_lost!(LOST_COPY)
      # Every WABA, not just the primary: the token is per WABA but the APP is
      # one, so removing it kills every token Meta ever issued us for this
      # customer. A second WABA left reading "connected" would keep sending into
      # a dead credential and report the failures one message at a time.
      #
      # Narrow the same way the workspace check above is — a WABA the customer
      # disconnected on purpose, or one that never connected, has nothing to lose.
      workspace.wabas.where(primary: false, connection_status: %w[connected connecting]).each do |waba|
        waba.connection_lost!(LOST_COPY)
      end
      notify(workspace) unless already_lost
    end

    # A backlog row can be older than the connection it just matched — the
    # customer removed the app, then reconnected, and only the reconnect taught
    # us their id. Acting on it then would disconnect a working connection using
    # a callback about a token that no longer exists.
    def superseded?(workspace)
      proof = [ workspace.token_verified_at, workspace.connected_at ].compact.max
      proof.present? && @record.created_at < proof
    end

    def notify(workspace)
      Notification.broadcast(
        workspace: workspace,
        kind: "system",
        title: "WhatsApp connection removed",
        body: LOST_COPY,
        link: "/settings"
      )
    rescue StandardError => e
      # The link and the status are the part that matters; a failed notification
      # must not roll them back or abort a backlog drain mid-sweep.
      Rails.logger.error("Meta::UserRequestResolver: couldn't notify workspace #{workspace.id}: #{e.class}")
    end
  end
end
