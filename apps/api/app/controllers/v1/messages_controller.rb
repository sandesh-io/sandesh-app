module V1
  # Per-message actions in the inbox: emoji reactions.
  class MessagesController < ApplicationController
    before_action :load_message

    # POST /v1/messages/:id/reaction  body: { emoji }
    # Replaces any existing business reaction, exactly as WhatsApp does.
    def react
      emoji = params[:emoji].to_s.strip
      return render json: { error: "Pick an emoji." }, status: :unprocessable_entity if emoji.empty?

      # Meta only accepts reactions to messages the customer sent us. Reacting to our
      # own outbound message is not a Cloud API capability — refuse rather than store
      # a reaction the customer will never see.
      if @message.direction != "inbound"
        return render json: { error: "WhatsApp only lets a business react to messages the customer sent." },
                      status: :unprocessable_entity
      end
      if MessageReaction.target_too_old?(@message)
        return render json: { error: "WhatsApp won't deliver a reaction to a message older than 30 days." },
                      status: :unprocessable_entity
      end

      result = Whatsapp::Client.for(@message.phone_number)
                               .send_reaction(contact: @message.contact, wa_message_id: @message.wa_message_id, emoji:)
      unless result.ok?
        return render json: { error: result.error || "WhatsApp rejected the reaction." }, status: :bad_gateway
      end

      MessageReaction.set!(message: @message, actor: "agent", emoji:, user: current_user,
                           wa_message_id: result.wa_message_id)
      render json: @message.reload.inbox_json, status: :created
    end

    # DELETE /v1/messages/:id/reaction — take the business reaction back off.
    def unreact
      reaction = @message.reactions.by_agent.first
      return render json: @message.inbox_json if reaction.nil?

      # Best-effort on Meta's side (see Whatsapp::Client#remove_reaction): the local
      # record goes either way, so the inbox can't be stuck showing an emoji the agent
      # already cleared.
      Whatsapp::Client.for(@message.phone_number)
                      .remove_reaction(contact: @message.contact, wa_message_id: @message.wa_message_id)
      reaction.destroy!
      render json: @message.reload.inbox_json
    end

    private

    # Workspace scoping alone is not enough here. These actions reach a message by
    # id without ever touching the conversations scope, and both render inbox_json
    # (body, contact, reaction authors) while react also fires a real reaction at
    # the customer — so on a private inbox this is a read *and* a write into a
    # teammate's thread unless it goes through the same gate.
    def load_message
      @message = current_workspace.messages.find(params[:id])
      return unless current_workspace.private_inbox?

      convo = visible_conversations.find_by(contact_id: @message.contact_id, phone_number_id: @message.phone_number_id)
      raise ActiveRecord::RecordNotFound if convo.nil?
    end
  end
end
