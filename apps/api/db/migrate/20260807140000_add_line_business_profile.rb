# Phase 3: the WhatsApp business profile is per PHONE NUMBER at Meta
# (`/{phone-number-id}/whatsapp_business_profile`) — the about text, address and
# website a customer sees when they tap the business name in a chat. Under
# Design A every line is its own front door, so each one carries its own.
#
# `workspaces.meta_business_profile` already holds this for the default line
# only; it stays, written from the same source, so nothing reading it breaks.
#
# Neither is `workspaces.business_profile`, which is free text the OWNER writes
# for the AI responder and which Meta never sees. Three similarly named things,
# one of them a genuine collision — hence this comment and the doc section.
class AddLineBusinessProfile < ActiveRecord::Migration[8.1]
  def change
    # Meta's own profile for this line, as last read back from the Graph API.
    # Stored whole rather than as columns: Meta owns the field list, and a
    # column per field would need a migration every time it moves.
    add_column :phone_numbers, :meta_business_profile, :jsonb, default: {}, null: false
  end
end
