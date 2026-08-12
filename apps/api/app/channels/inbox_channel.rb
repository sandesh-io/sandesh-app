# The one channel the inbox subscribes to. It carries change notifications for
# conversations and their messages; the client refetches on each (docs/REALTIME.md).
#
# There is no per-conversation channel and no `perform` action: a socket that
# accepted client-named streams would let a member subscribe to a thread the
# private-inbox rules hide from them. Streams are chosen here, from the
# connection's identity, and nothing the browser sends can widen them.
class InboxChannel < ApplicationCable::Channel
  def subscribed
    Inbox::Broadcast.streams_for(current_user).each { |stream| stream_from stream }
  end
end
