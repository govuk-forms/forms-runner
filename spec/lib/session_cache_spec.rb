require "rails_helper"

RSpec.describe SessionCache do
  include_context "with the Redis session store"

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

  context "when Redis is unavailable" do
    let(:cache) { described_class.new(url: "redis://localhost:1/0") }

    before do
      allow(Rails.logger).to receive(:warn)
      allow(Sentry).to receive(:capture_exception)
    end

    it "starts a new session" do
      response = make_request("/save")

      expect(response.status).to eq 200
    end

    it "logs that it cannot connect" do
      make_request("/save")

      expect(Rails.logger).to have_received(:warn).with("Unable to connect to Redis session store", hash_including(exception: "Redis::CannotConnectError")).at_least(:once)
    end

    it "reports the error to Sentry" do
      make_request("/save")

      expect(Sentry).to have_received(:capture_exception).with(an_instance_of(Redis::CannotConnectError)).at_least(:once)
    end
  end

  context "when reading the session times out" do
    it "fails the request without replacing the session" do
      session_id = session_id_from(make_request("/save"))
      make_redis_fail(:get)

      expect { make_request("/", session_id:) }.to raise_error(Redis::TimeoutError)
      expect(redis.get(redis_key(session_id))).to include('"answers"')
    end
  end

  context "when saving the session fails" do
    it "fails the request" do
      make_redis_fail(:set)

      expect { make_request("/save") }.to raise_error(Redis::TimeoutError)
    end
  end

  context "when the session was saved by redis-session-store" do
    let(:session_id) { SecureRandom.hex(16) }
    let(:old_key) { "session:#{private_id(session_id)}" }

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
