module Inbox
  # Realtime fan-out for the inbox (docs/REALTIME.md). Every event is a
  # *notification that something changed*, never the thing that changed: ids
  # only, and the client refetches through the ordinary authorised endpoints.
  #
  # Two reasons it works this way, and both are load-bearing:
  #
  # 1. Postgres caps a NOTIFY payload at 8000 bytes and the Action Cable adapter
  #    interpolates it straight into the statement, so an oversized broadcast
  #    RAISES inside the webhook job rather than truncating. A 4096-character
  #    multi-byte inbound message can clear that on its own.
  # 2. A stream is authorised once, at subscribe. Shipping message bodies down
  #    it would mean re-deciding visibility per record inside the broadcaster —
  #    a second, divergent copy of ApplicationController#visible_conversations.
  #    Sending an id instead makes the refetch pass through the real gate.
  class Broadcast
    EVENTS = %w[message.created message.status conversation.updated].freeze

    class << self
      # Streams a socket subscribes to. Deliberately a superset of what that
      # user can receive: the *broadcaster* decides per event, against the
      # workspace's visibility setting as it is at that moment. Deciding at
      # subscribe time instead would leave a socket opened under a shared inbox
      # still receiving everything after the owner switched the workspace to
      # private.
      def streams_for(user)
        streams = [ workspace_stream(user.workspace_id), user_stream(user.id) ]
        streams << owners_stream(user.workspace_id) if user.owner?
        streams
      end

      def workspace_stream(workspace_id) = "inbox:workspace:#{workspace_id}"
      def owners_stream(workspace_id)    = "inbox:workspace:#{workspace_id}:owners"
      def user_stream(user_id)           = "inbox:user:#{user_id}"

      def message_created(message, conversation)
        emit(conversation, "message.created",
             message_id: message.id, direction: message.direction)
      end

      def message_status(message, conversation)
        emit(conversation, "message.status",
             message_id: message.id, status: message.status)
      end

      # `also_notify` exists for one case: reassignment on a private inbox. The
      # thread's new streams do not include the member who just lost it, so
      # without this their list keeps a row they can no longer open.
      def conversation_updated(conversation, also_notify: nil)
        extra = Array(also_notify).compact.map { |user_id| user_stream(user_id) }
        emit(conversation, "conversation.updated", extra_streams: extra)
      end

      private

      # Mirrors ApplicationController#visible_conversations exactly: on a shared
      # inbox everyone sees every thread, on a private one the owner sees all and
      # a member sees only what is assigned to them. An unassigned thread on a
      # private inbox reaches owners alone — which is also who can act on it.
      def targets(conversation)
        workspace = conversation.workspace
        return [ workspace_stream(workspace.id) ] unless workspace.private_inbox?

        [
          owners_stream(workspace.id),
          conversation.assigned_user_id && user_stream(conversation.assigned_user_id)
        ].compact
      end

      def emit(conversation, event, extra_streams: [], **extra)
        payload = {
          event:,
          conversation_id: conversation.id,
          contact_id: conversation.contact_id,
          phone_number_id: conversation.phone_number_id,
          at: Time.current.iso8601
        }.merge(extra)

        streams = (targets(conversation) + extra_streams).uniq

        # After the write lands, never before: a client that refetches on an
        # event must find the row the event is about. Outside a transaction this
        # runs immediately, so controller call sites behave the same as the
        # webhook job's.
        ActiveRecord.after_all_transactions_commit do
          streams.each { |stream| ActionCable.server.broadcast(stream, payload) }
        rescue StandardError => e
          # A realtime hint is a convenience; the inbox still has its polling
          # fallback. Losing one must never fail the send that caused it, and
          # must never hand Meta a non-200 it will retry forever.
          Rails.error.report(e, context: { stream: streams, event: })
        end
      end
    end
  end
end
