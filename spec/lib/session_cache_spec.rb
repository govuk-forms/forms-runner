require "rails_helper"

# These specs use a real Redis, because the rest of the test suite keeps
# sessions in cookies and so never exercises the session store we use in
# production. CI sets TEST_REDIS_URL. To run them locally, start Redis and set
# it too, for example TEST_REDIS_URL=redis://localhost:6379/15. They delete any
# keys starting "session:" from that database.
RSpec.describe SessionCache do
  let(:redis_url) { ENV["TEST_REDIS_URL"] }
  let(:redis) { Redis.new(url: redis_url) }
  let(:cache) { described_class.new(url: redis_url) }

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
    ActionDispatch::Cookies.new(
      ActionDispatch::Session::CacheStore.new(session_app, key: "_forms", cache:),
    )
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

  def redis_key(session_id)
    "session:_session_id:#{Rack::Session::SessionId.new(session_id).private_id}"
  end

  it "saves the session in Redis as JSON" do
    session_id = session_id_from(make_request("/save"))

    expect(redis.get(redis_key(session_id))).to include('"answers":{"12345":{"1":{"text":"Hello"}')
  end

  it "reads the session back on the next request" do
    session_id = session_id_from(make_request("/save"))

    response = make_request("/", session_id:)

    expect(JSON.parse(response.body)).to eq("answers" => answers, "authenticated_at" => 1_766_000_000)
  end

  it "expires the session in Redis after 20 hours" do
    session_id = session_id_from(make_request("/save"))

    expect(redis.ttl(redis_key(session_id))).to be_within(5).of(20.hours.to_i)
  end

  it "uses a cookie that expires when the browser is closed" do
    set_cookie = make_request("/save").headers["set-cookie"]

    expect(set_cookie).not_to match(/expires=|max-age=/i)
  end

  it "deletes the session from Redis when it is reset" do
    session_id = session_id_from(make_request("/save"))

    make_request("/reset", session_id:)

    expect(redis.exists?(redis_key(session_id))).to be false
  end

  it "starts a new session when Redis is unavailable" do
    allow(ActiveSupport.error_reporter).to receive(:report)
    unavailable = described_class.new(url: "redis://localhost:1/0")
    app = ActionDispatch::Cookies.new(ActionDispatch::Session::CacheStore.new(session_app, key: "_forms", cache: unavailable))

    status, = app.call(Rack::MockRequest.env_for("/save", Rails.application.env_config.dup))

    expect(status).to eq 200
    expect(ActiveSupport.error_reporter).to have_received(:report).with(an_instance_of(Redis::CannotConnectError), any_args).at_least(:once)
  end

  context "when the session was saved by redis-session-store" do
    let(:session_id) { SecureRandom.hex(16) }
    let(:old_key) { "session:#{Rack::Session::SessionId.new(session_id).private_id}" }

    before do
      redis.setex(old_key, 1.hour.to_i, { "answers" => answers }.to_json)
    end

    it "reads the session" do
      response = make_request("/", session_id:)

      expect(JSON.parse(response.body)).to eq("answers" => answers)
    end

    it "moves the session to the new key" do
      make_request("/", session_id:)

      expect(redis.exists?(old_key)).to be false
      expect(redis.ttl(redis_key(session_id))).to be_within(5).of(20.hours.to_i)
    end

    it "saves changes to the session" do
      make_request("/add", session_id:)

      response = make_request("/", session_id:)

      expect(JSON.parse(response.body)).to eq("answers" => answers, "extra" => "added")
    end

    it "does not use the old session after it has been reset" do
      make_request("/reset", session_id:)

      response = make_request("/", session_id:)

      expect(JSON.parse(response.body)).to eq({})
    end
  end
end
