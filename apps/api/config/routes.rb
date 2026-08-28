Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check

  namespace :v1 do
    post "auth/signup", to: "auth#signup"
    post "auth/login", to: "auth#login"
    get "auth/me", to: "auth#me"
    # Short-lived credential for the WebSocket handshake, which cannot send an
    # Authorization header (docs/REALTIME.md).
    resource :cable_ticket, only: :create, controller: "cable_tickets"

    resource :summary, only: :show, controller: "summaries"
    resource :settings, only: %i[show update], controller: "settings"
    resource :account, only: :update, controller: "account"
    resource :workspace, only: %i[show update destroy], controller: "workspaces"
    resources :team, only: %i[index update destroy], controller: "team" do
      collection { post :leave }
    end
    resources :invitations, only: %i[index create destroy] do
      member { post :resend }
    end
    get "invite/:token", to: "invitations#preview"
    post "invite/:token/accept", to: "invitations#accept"
    resources :notifications, only: :index do
      member { patch :read }
      collection { post :read_all }
    end
    get "connection", to: "connection#show"
    post "connection/verify", to: "connection#verify"
    # Embedded Signup (docs/TECH_PROVIDER.md Phase 3). `simulate` stands in
    # while this server has no Meta app configured.
    post "connection/embedded_signup", to: "connection#embedded_signup"
    post "connection/simulate", to: "connection#simulate"
    # Customer-initiated: tells Meta to stop, clears the token, keeps the data.
    delete "connection", to: "connection#disconnect"
    resources :phone_numbers, only: %i[index create update destroy] do
      collection { post :sync }
      # Meta's ownership check for a line added after Embedded Signup. Strictly
      # ordered — request, then verify (which chains registration).
      member do
        post :request_code
        post :verify_code
        # The profile a customer sees in WhatsApp for THIS line. Unrelated to
        # settings' `business_profile`, which is AI-responder free text.
        get :profile
        patch :profile, action: :update_profile
      end
    end

    resources :contacts, only: %i[index show create update destroy] do
      collection do
        post :import
        post :bulk
      end
      member do
        patch :opt_in
        patch :opt_out
      end
    end
    resources :message_templates, only: %i[index create destroy] do
      collection do
        get :library
        post :sync
      end
      member do
        post :duplicate
        post :resubmit
      end
    end
    resources :campaigns, only: %i[index show create update destroy] do
      collection { post :estimate }
      member do
        post :launch
        post :pause
        post :resume
        post :cancel
        post :duplicate
      end
    end
    resources :conversations, only: %i[index show create] do
      member do
        post :reply
        post :send_template
        post :suggest
        patch :assign
        patch :status
        patch :read
      end
      resources :notes, only: :create, controller: "conversation_notes"
    end
    resources :messages, only: [] do
      member do
        post :reaction, action: :react
        delete :reaction, action: :unreact
      end
    end
    resources :canned_replies, only: %i[index create update destroy]
    resources :segments, only: %i[index create update destroy]
  end

  # Operator console: separate admin identity, cross-tenant by design.
  namespace :admin do
    post "auth/login", to: "auth#login"
    get "auth/me", to: "auth#me"
    get "dashboard", to: "dashboard#show"
    get "notifications", to: "notifications#index"
    get "audit_logs", to: "audit_logs#index"
    resources :workspaces, only: %i[index show update destroy] do
      member do
        post :suspend
        post :unsuspend
      end
    end
    resources :users, only: %i[index show update] do
      member do
        post :disable
        post :enable
      end
    end
    # Deletion / deauthorization backlog: the requests automatic linkage
    # couldn't attach to a workspace still have to be answerable by hand.
    resources :meta_requests, only: %i[index show update]
    resources :templates, only: %i[index show] do
      member do
        post :block
        post :unblock
      end
    end
  end

  # Meta webhook: GET = verify handshake, POST = events (unauthenticated by design)
  get "webhooks/whatsapp", to: "webhooks/whatsapp#verify"
  post "webhooks/whatsapp", to: "webhooks/whatsapp#receive"

  # Meta app lifecycle callbacks (signed_request, unauthenticated by design).
  # Both URLs go in the Meta app dashboard → Settings → Basic, and must be live
  # before App Review. The GET is the public status page handed to the user.
  post "meta/deauthorize", to: "meta/callbacks#deauthorize"
  post "meta/data-deletion", to: "meta/callbacks#data_deletion"
  get "meta/data-deletion/:confirmation_code", to: "meta/callbacks#deletion_status", as: :meta_deletion_status
end
