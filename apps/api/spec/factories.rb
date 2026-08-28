FactoryBot.define do
  factory :workspace do
    name { "Sandesh HQ" }

    # A workspace is live when credentials resolve — there is no mode switch to flip.
    trait :live do
      sequence(:phone_number_id) { |n| "1000000#{format('%04d', n)}" }
      waba_id { "20000000001" }
      access_token { "EAAG-test-token" }
    end
  end

  factory :meta_business do
    workspace
    sequence(:meta_business_id) { |n| "5000000#{format('%04d', n)}" }
    name { "Bright Coffee Pty Ltd" }
  end

  # The asset-graph node that holds the token. `primary` defaults true and is
  # DB-unique per workspace — a second WABA on the same workspace must be
  # created with `primary: false`.
  factory :waba do
    workspace
    sequence(:waba_id) { |n| "4000000#{format('%04d', n)}" }
    access_token { "EAAG-waba-token" }
    token_source { "embedded_signup" }
    connection_status { "connected" }
  end

  # Rarely needed directly: creating a workspace already creates its default
  # row (Workspace#sync_default_phone_number). This is for explicit extra lines.
  factory :phone_number do
    workspace
    sequence(:meta_phone_number_id) { |n| "3000000#{format('%04d', n)}" }
  end

  factory :user do
    workspace
    name { Faker::Name.name }
    sequence(:email) { |n| "user#{n}@example.com" }
    password { "password1234" }
    role { "owner" }

    trait :disabled do
      disabled_at { 1.hour.ago }
    end
  end

  factory :admin_user do
    name { "Platform Operator" }
    sequence(:email) { |n| "admin#{n}@sandesh.dev" }
    password { "password1234" }
    role { "super_admin" }
  end

  factory :admin_audit_log do
    admin_user
    action { "workspace.update" }
  end

  factory :invitation do
    workspace
    sequence(:email) { |n| "invitee#{n}@example.com" }
    role { "member" }

    trait :expired do
      expires_at { 1.day.ago }
    end
  end

  factory :contact do
    workspace
    name { Faker::Name.name }
    sequence(:wa_id) { |n| "6141000#{format('%04d', n)}" }
    opt_in_status { "opted_in" }
    opted_in_at { 1.day.ago }
    opt_in_source { "website_form" }
  end

  factory :message_template do
    workspace
    sequence(:name) { |n| "offer_#{n}" }
    language { "en" }
    category { "MARKETING" }
    status { "approved" }
    body { "Hi {{1}}! Our sale is on — {{2}} off. Reply STOP to opt out." }
    variables { [ "Customer name", "Discount" ] }

    trait :blocked do
      blocked_at { 1.hour.ago }
      blocked_reason { "Misleading claims" }
    end

    # Meta owns the copy of an authentication template; {{1}} is the one-time
    # code and the only thing Sandesh supplies.
    trait :authentication do
      category { "AUTHENTICATION" }
      body { "{{1}} is your verification code." }
      variables { [ "Code" ] }
    end
  end

  factory :campaign do
    workspace
    message_template { association :message_template, workspace: }
    name { "Test campaign" }
    variable_values { [ "", "20%" ] }
  end

  factory :message do
    workspace
    contact { association :contact, workspace: }
    direction { "outbound" }
    body { "Hello" }
    status { "sent" }
  end
end
