# Tech Provider Phase 2 + 3 (docs/TECH_PROVIDER.md): the lifecycle of a
# customer's WhatsApp connection, and the provenance of the credentials behind
# it, now that Embedded Signup can fill them in without anyone pasting a token.
#
# `mode` and `live?` stay derived — nothing here is a transport switch. These
# columns record the facts credential presence CANNOT tell you: an Embedded
# Signup still in flight, a token Meta revoked, an app the customer removed.
class AddConnectionLifecycle < ActiveRecord::Migration[8.1]
  def change
    # not_connected → connecting → connected, with connection_lost (token dead,
    # data intact) and disconnected (customer removed the app) as the exits.
    add_column :workspaces, :connection_status, :string, null: false, default: "not_connected"
    # "manual" is every existing workspace: somebody typed the token into
    # Settings. Embedded Signup connections are distinguishable because they can
    # be re-run without the customer knowing what a WABA ID is.
    add_column :workspaces, :token_source, :string, null: false, default: "manual"

    # The customer's own Business Portfolio — Sandesh never owns it, which is
    # the whole point of the Tech Provider split (Meta bills the customer).
    add_column :workspaces, :meta_business_id, :string
    add_column :workspaces, :meta_business_name, :string
    # Whatever debug_token reports as the owner of the business integration
    # system user token. NOT the Facebook user id the deauthorize callback
    # carries — see docs/TECH_PROVIDER.md; the two may not be linkable.
    add_column :workspaces, :meta_system_user_id, :string
    # WABA-level review state from Meta (PENDING / APPROVED / REJECTED).
    add_column :workspaces, :account_review_status, :string
    add_column :workspaces, :connected_at, :datetime
    # Last failure, surfaced in Settings. A connection attempt that dies at
    # Meta must leave an explanation behind, not just a status.
    add_column :workspaces, :connection_error, :text
    # Meta's own business profile (about/description/vertical/websites), pulled
    # during initial sync. Deliberately NOT `business_profile` — that column is
    # free text the owner writes for the AI responder, and clobbering it would
    # silently rewrite their auto-reply context.
    add_column :workspaces, :meta_business_profile, :jsonb, null: false, default: {}
    # Six-digit two-step PIN used to register numbers on the Cloud API. Needed
    # again to re-register or migrate a number, so it is stored, encrypted.
    add_column :workspaces, :two_step_pin, :text

    add_check_constraint :workspaces,
                         "connection_status IN ('not_connected', 'connecting', 'connected', 'connection_lost', 'disconnected')",
                         name: "workspaces_connection_status_check"
    add_check_constraint :workspaces,
                         "token_source IN ('manual', 'embedded_signup')",
                         name: "workspaces_token_source_check"
    add_index :workspaces, :meta_system_user_id, where: "meta_system_user_id IS NOT NULL"

    # Cloud API sending fails until POST /{phone_number_id}/register succeeds —
    # a line can exist at Meta, be synced here, and still be unable to send.
    add_column :phone_numbers, :registered_at, :datetime
    # Meta's per-number facts, mirrored by PhoneNumberSync alongside quality.
    # `meta_status` is Meta's own `status` field (CONNECTED / PENDING / …) — a
    # number must read CONNECTED before it can send or receive.
    #
    #
    # `messaging_tier` holds Meta's daily-conversation tier (TIER_250 …
    # TIER_UNLIMITED). Deliberately NOT named messaging_limit_tier: Meta
    # deprecated that field, and the two live surfaces disagree on the
    # replacement name (`max_daily_conversations_per_business` on the
    # phone_number_quality_update webhook, `whatsapp_business_manager_messaging_limit`
    # on the phone number node, both checked 2026-08-03). Only the webhook — the
    # verified one — writes this column; PhoneNumberSync stays out of it, because
    # an unknown name in `fields=` fails the whole request with error 100 and
    # takes every number down with it.
    add_column :phone_numbers, :code_verification_status, :string
    add_column :phone_numbers, :meta_status, :string
    add_column :phone_numbers, :name_status, :string
    add_column :phone_numbers, :messaging_tier, :string

    # Existing connections are already connected — without this they would all
    # read "not_connected" and the onboarding gate would lock out live
    # workspaces. ENV-credential workspaces have a NULL access_token and are
    # deliberately left alone: Workspace#connection_state derives their state
    # from resolved credentials instead.
    reversible do |dir|
      dir.up do
        execute <<~SQL.squish
          UPDATE workspaces
             SET connection_status = 'connected',
                 connected_at = COALESCE(token_verified_at, created_at)
           WHERE access_token IS NOT NULL
        SQL
      end
    end
  end
end
