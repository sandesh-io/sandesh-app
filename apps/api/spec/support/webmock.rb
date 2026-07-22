require "webmock/rspec"

# No spec may hit the network. Anything talking to graph.facebook.com must stub
# it explicitly — the mock transport (Whatsapp::MockClient) never gets here.
WebMock.disable_net_connect!(allow_localhost: true)
