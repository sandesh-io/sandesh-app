module AuthHelpers
  def auth_headers(user)
    { "Authorization" => "Bearer #{user.api_token}" }
  end

  def admin_auth_headers(admin)
    { "Authorization" => "Bearer #{admin.admin_token}" }
  end
end

RSpec.configure do |config|
  config.include AuthHelpers, type: :request
end
