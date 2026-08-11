module V1
  # The workspace's WhatsApp lines. Reading is open to every member (the inbox
  # line filter needs the list); changing lines re-points where customer
  # conversations and campaigns run, so every mutation is owner-only.
  class PhoneNumbersController < ApplicationController
    before_action :require_owner!, except: :index

    def index
      numbers = current_workspace.phone_numbers.includes(:assigned_user).order(:id).to_a
      thread_counts = current_workspace.conversations.group(:phone_number_id).count
      default_id = numbers.first&.id # ordered by id — first is the default line
      render json: {
        phone_numbers: numbers.map { |n| serialize(n, thread_counts[n.id] || 0, default_id:) },
        campaign_phone_number_id: current_workspace.campaign_phone_number&.id
      }
    end

    # POST /v1/phone_numbers — register a line already provisioned at Meta.
    def create
      number = current_workspace.phone_numbers.create!(number_params)
      render json: serialize(number, 0), status: :created
    rescue ActiveRecord::RecordNotUnique => e
      render_not_unique(e)
    end

    # PATCH /v1/phone_numbers/:id — purpose, assignment, labels, meta id.
    def update
      number = current_workspace.phone_numbers.find(params[:id])
      # One transaction: the default row and the legacy workspace columns mirror
      # each other, and a half-applied edit would desync them. Both directions
      # are written so the workspace-side sync callback re-mirrors identical
      # values instead of clobbering this request's edits.
      ActiveRecord::Base.transaction do
        number.update!(number_params)
        if number.default_line?
          mirror = {}
          mirror[:phone_number_id] = number.meta_phone_number_id if current_workspace.phone_number_id != number.meta_phone_number_id
          mirror[:business_phone_number] = number.display_phone_number if current_workspace.business_phone_number != number.display_phone_number
          current_workspace.update!(mirror) if mirror.any?
        end
      end
      render json: serialize(number.reload, current_workspace.conversations.where(phone_number: number).count)
    rescue ActiveRecord::RecordNotUnique => e
      render_not_unique(e)
    end

    # DELETE /v1/phone_numbers/:id — remove a line from the account.
    #
    # Two different things wear this verb, and the difference is history:
    #
    #   - A line that ever carried a thread, or was ever registered at Meta, is
    #     DEREGISTERED and RETIRED. The row, its conversations and every message
    #     on it stay exactly where they are. Deleting them to reflect a
    #     Meta-side removal would destroy the customer's record of what was
    #     said and the evidence behind every consent decision on that line.
    #   - A line that was never registered and never carried a thread is a typo
    #     row. Nothing is lost by deleting it, and leaving retired typo rows in
    #     the settings list forever helps nobody.
    #
    # The default line is neither: it mirrors the workspace connection and is
    # refused by the model in both directions.
    def destroy
      number = current_workspace.phone_numbers.find(params[:id])
      return render json: { error: PhoneNumber::DEFAULT_LINE_LOCKED }, status: :unprocessable_entity if number.default_line?

      unless retirable?(number)
        return head :no_content if number.destroy

        return render json: { error: number.errors.full_messages.to_sentence }, status: :unprocessable_entity
      end

      result = Whatsapp::NumberDeregistration.call(number)
      # A Meta-side failure does not block the local retirement. The customer
      # asked for this line to stop sending; refusing on Meta's behalf would
      # leave it live in Sandesh, still picked for campaigns, while they believe
      # it is gone. Retire it and say what Meta said.
      number.deactivate!
      payload = serialize(number.reload, current_workspace.conversations.where(phone_number: number).count)
      if result.ok?
        render json: payload
      else
        render json: { error: result.error }.merge(payload), status: :unprocessable_entity
      end
    end

    # POST /v1/phone_numbers/sync — mirror the WABA's registered numbers so
    # nobody types phone_number_ids by hand. Live workspaces only.
    def sync
      result = Whatsapp::PhoneNumberSync.call(current_workspace)
      if result.ok?
        render json: { synced: result.synced, skipped: result.skipped }
      else
        render json: { error: result.error }, status: :unprocessable_entity
      end
    end

    # POST /v1/phone_numbers/:id/request_code — ask Meta to send this line an
    # OTP. Step one of two; nothing about the line changes until verify.
    def request_code
      number = current_workspace.phone_numbers.find(params[:id])
      result = Whatsapp::NumberVerification.request_code(number, code_method: params[:code_method], language: params[:language])
      render_verification(result, number)
    end

    # POST /v1/phone_numbers/:id/verify_code — hand Meta the code, then register
    # the line on the Cloud API. Both halves are the service's job: a response
    # that said "verified" over an unregistered line would describe a number
    # that still cannot send a single message.
    def verify_code
      number = current_workspace.phone_numbers.find(params[:id])
      result = Whatsapp::NumberVerification.verify_code(number, code: params[:code])
      render_verification(result, number)
    end

    # GET /v1/phone_numbers/:id/profile — Meta's live profile for this line.
    # Reading is owner-only like every other line mutation: the profile carries
    # the business address and contact email.
    def profile
      number = current_workspace.phone_numbers.find(params[:id])
      render_profile(Whatsapp::BusinessProfile.fetch(number))
    end

    # PATCH /v1/phone_numbers/:id/profile — write it, then re-read from Meta.
    # Only the keys sent are written; Meta treats a field it receives as the new
    # value, so a nil for something the customer didn't touch would blank it.
    def update_profile
      number = current_workspace.phone_numbers.find(params[:id])
      render_profile(Whatsapp::BusinessProfile.update(number, profile_params))
    end

    private

    def profile_params
      params.permit(:about, :address, :description, :email, :vertical, websites: []).to_h
    end

    def render_profile(result)
      if result.ok?
        render json: { profile: result.profile }
      else
        render json: { error: result.error }, status: :unprocessable_entity
      end
    end

    # Does this line carry anything worth keeping? Registration counts as well
    # as traffic: a line Meta ever accepted is a real asset with a real history
    # at Meta's end, even if nobody messaged it from here yet.
    def retirable?(number)
      number.deactivated? || number.registered_at.present? ||
        number.conversations.exists? || number.messages.exists?
    end

    # The line's own state ships with the error too — the failure usually
    # changed something (a code was requested, or verification landed and only
    # registration failed), and the card has to redraw from fact, not guesswork.
    def render_verification(result, number)
      payload = serialize(number.reload, current_workspace.conversations.where(phone_number: number).count)
                  .merge(simulated: result.simulated)
      if result.ok?
        render json: payload
      else
        render json: { error: result.error }.merge(payload), status: :unprocessable_entity
      end
    end

    # Two distinct unique indexes can fire here; the copy must say which rule bit.
    def render_not_unique(error)
      message =
        if error.message.include?("index_phone_numbers_one_campaign_line")
          "This workspace already has a campaign line — change the existing one instead."
        else
          "That phone number ID is already connected."
        end
      render json: { error: message }, status: :unprocessable_entity
    end

    def number_params
      permitted = params.permit(:meta_phone_number_id, :display_phone_number, :display_name, :purpose, :assigned_user_id)
      # Resolve assignment through the workspace's own users — an unscoped id
      # would hand a line (and every thread on it) to another tenant's member.
      if permitted.key?(:assigned_user_id)
        permitted[:assigned_user_id] =
          permitted[:assigned_user_id].presence && current_workspace.users.find(permitted[:assigned_user_id]).id
      end
      permitted
    end

    # The shared line shape plus the two things only this list knows: who the
    # line is assigned to and how much traffic it carries. The rest comes from
    # Connections::LineSerializer so this list and the connection card can never
    # describe the same line differently.
    def serialize(number, thread_count, default_id: nil)
      Connections::LineSerializer.call(number, default_line: default_id).merge(
        assigned_user: number.assigned_user&.slice(:id, :name),
        thread_count:,
        created_at: number.created_at
      )
    end
  end
end
