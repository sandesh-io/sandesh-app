module V1
  # Internal notes on a conversation — teammate-only, never sent to the customer.
  class ConversationNotesController < ApplicationController
    def create
      convo = current_workspace.conversations.find(params[:conversation_id])
      note = convo.conversation_notes.create!(user: current_user, body: params[:body].to_s.strip)
      render json: note.as_json(only: %i[id body created_at]).merge(author: current_user.name), status: :created
    end
  end
end
