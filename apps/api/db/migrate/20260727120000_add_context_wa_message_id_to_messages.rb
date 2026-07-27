class AddContextWaMessageIdToMessages < ActiveRecord::Migration[8.1]
  # Meta stamps a reply with `messages[].context.id` — the wamid of the message the
  # customer quoted. Storing it lets us link an inbound reply back to the campaign
  # message it answered (drives replied_count) and later render the quoted bubble.
  # Nullable: most inbounds are not replies. Indexed for the "already replied to this
  # message?" lookup that keeps replied_count from inflating on repeat replies.
  def change
    add_column :messages, :context_wa_message_id, :string
    add_index :messages, :context_wa_message_id, where: "context_wa_message_id IS NOT NULL"
  end
end
