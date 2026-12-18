# Runs requests through SessionCacheStore and SessionCache with a real Redis,
# because the rest of the test suite keeps sessions in cookies and so never
# exercises the session store we use in production.
#
# CI sets TEST_REDIS_URL. To run these specs locally, start Redis and set it
# too, for example TEST_REDIS_URL=redis://localhost:6379/15. They delete any
# keys starting "session:" from that database.
RSpec.shared_context "with the Redis session store" do
  let(:redis_url) { ENV["TEST_REDIS_URL"] }
  let(:redis) { Redis.new(url: redis_url) }
  let(:cache) { SessionCache.new(url: redis_url) }

  let(:answers) { { "12345" => { "1" => { "text" => "Hello" }, "2" => [{ "number" => 3 }] } } }

  let(:session_app) do
    lambda do |env|
      request = ActionDispatch::Request.new(env)
      session = request.session

      case request.path
      when "/save"
        session[:answers] = answers
        session[:authenticated_at] = 1_766_000_000
      when "/add"
        session[:extra] = "added"
      when "/reset"
        request.reset_session
      end

      [200, { "content-type" => "application/json" }, [session.to_hash.except("session_id").to_json]]
    end
  end

  let(:app) do
    ActionDispatch::Cookies.new(SessionCacheStore.new(session_app, key: "_forms", cache:))
  end

  before do
    skip "Set TEST_REDIS_URL to run specs that need Redis" if redis_url.blank?

    redis.scan_each(match: "session:*").each { |key| redis.del(key) }
  end

  def make_request(path, session_id: nil)
    env = Rack::MockRequest.env_for(path, Rails.application.env_config.dup)
    env["HTTP_COOKIE"] = "_forms=#{session_id}" if session_id
    Rack::MockResponse.new(*app.call(env))
  end

  def session_id_from(response)
    response.headers["set-cookie"][/\A_forms=([^;]+)/, 1]
  end

  def private_id(session_id)
    Rack::Session::SessionId.new(session_id).private_id
  end

  def redis_key(session_id)
    "session:_session_id:#{private_id(session_id)}"
  end

  # Gives the cache a Redis connection on which the given command fails
  def make_redis_fail(command, with: Redis::TimeoutError)
    failing_connection = Redis.new(url: redis_url)
    allow(failing_connection).to receive(command).and_raise(with)
    allow(cache).to receive(:redis).and_return(failing_connection)
  end
end
