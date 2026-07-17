module Whatsapp
  # Mock transport: same interface as Client, no network. Delivery/read/reply
  # progression is simulated by MockLifecycleJob so the product demos without
  # a Meta account.
  class MockClient
    def initialize(workspace)
      @workspace = workspace
    end

    def send_template(contact:, template:, values:) = fake_success
    def send_text(contact:, body:) = fake_success

    private

    def fake_success
      Client::Result.new(ok: true, wa_message_id: "wamid.mock.#{SecureRandom.hex(8)}", error: nil)
    end
  end
end
