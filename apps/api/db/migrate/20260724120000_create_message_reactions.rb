class CreateMessageReactions < ActiveRecord::Migration[8.1]
  # Emoji reactions — a real Cloud API feature (send: type "reaction"; inbound
  # webhook: messages[].type == "reaction").
  #
  # One reactor may hold one reaction per message — a new emoji replaces the old,
  # an empty emoji removes it — so uniqueness is (message_id, actor), not
  # (message_id, actor, emoji). The business is a single reactor from the
  # customer's side no matter which agent clicked, hence actor ∈ (agent, contact)
  # with user_id kept only for internal attribution.
  def change
    create_table :message_reactions do |t|
      t.references :workspace, null: false, foreign_key: true # already indexed
      t.references :message, null: false, foreign_key: true   # already indexed
      t.references :user, null: true, foreign_key: true       # agent who reacted; null for the customer
      t.string :actor, null: false                            # agent | contact
      t.string :emoji, null: false
      t.string :wa_message_id                                 # the reaction message's own wamid (outbound only)
      t.timestamps

      t.check_constraint "actor IN ('agent','contact')", name: "message_reactions_actor_check"
      t.check_constraint "(actor = 'agent') = (user_id IS NOT NULL)", name: "message_reactions_actor_user_check"
    end

    # One live reaction per side per message — the DB, not the app, decides.
    add_index :message_reactions, %i[message_id actor], unique: true, name: "index_message_reactions_one_per_actor"
    add_index :message_reactions, :wa_message_id, unique: true, where: "wa_message_id IS NOT NULL"
  end
end
