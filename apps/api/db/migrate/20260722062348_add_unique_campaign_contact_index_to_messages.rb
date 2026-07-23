class AddUniqueCampaignContactIndexToMessages < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  # One campaign message per contact is the send-path invariant. CampaignSendJob's
  # exists? guard is a non-atomic check — two racing jobs (e.g. a double resume) can
  # both pass it and double-message a customer. The DB is the backstop.
  def change
    add_index :messages, [ :campaign_id, :contact_id ],
              unique: true, where: "campaign_id IS NOT NULL",
              name: "index_messages_on_campaign_id_and_contact_id",
              algorithm: :concurrently
  end
end
