require "webmock/rspec"

# Allow localhost so that feature specs can still talk to the browser and app server
WebMock.disable_net_connect!(allow_localhost: true)
