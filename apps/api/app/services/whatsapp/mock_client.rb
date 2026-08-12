module Whatsapp
  # Mock transport: same interface as Client, no network. Delivery/read/reply
  # progression is simulated by MockLifecycleJob so the product demos without
  # a Meta account.
  class MockClient
    def initialize(phone_number)
      @phone_number = phone_number
    end

    def send_template(contact:, template:, values:) = fake_success
    def send_text(contact:, body:) = fake_success
    def send_reaction(contact:, wa_message_id:, emoji:) = fake_success
    def remove_reaction(contact:, wa_message_id:) = fake_success
    def mark_read(wa_message_id) = fake_success

    private

    def fake_success
      Client::Result.new(ok: true, wa_message_id: "wamid.mock.#{SecureRandom.hex(8)}", error: nil, error_code: nil,
                         retryable: false)
    end
  end
end
