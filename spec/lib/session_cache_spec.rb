require "rails_helper"

RSpec.describe SessionCache do
  include_context "with the Redis session store"

  # The key and format must match redis-session-store's: see SessionCacheStore#cache_key
  it "saves the session as plain JSON under its private id" do
    session_id = session_id_from(make_request("/save"))

    saved_session = redis.get("session:#{private_id(session_id)}")

    expect(JSON.parse(saved_session)).to eq("answers" => answers, "authenticated_at" => 1_766_000_000)
  end

  it "saves and reads back answers with non-ASCII characters" do
    session_id = session_id_from(make_request("/save-non-ascii"))

    response = make_request("/", session_id:)

    expect(JSON.parse(response.body)).to eq("name" => "Siân Tŵr")
  end

  it "replaces a nested value set with a symbol key, rather than saving the key twice" do
    session_id = session_id_from(make_request("/sign-in?state=first"))

    make_request("/sign-in?state=second", session_id:)

    expect(redis.get(redis_key(session_id))).to eq('{"oidc":{"state_digest":"second"}}')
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

  it "keeps a session that was saved by redis-session-store" do
    session_id = SecureRandom.hex(16)
    redis.setex("session:#{private_id(session_id)}", 1.hour.to_i, { "answers" => answers }.to_json)

    make_request("/add", session_id:)
    response = make_request("/", session_id:)

    expect(JSON.parse(response.body)).to eq("answers" => answers, "extra" => "added")
  end

  it "starts a new session if the saved one is not JSON" do
    session_id = SecureRandom.hex(16)
    redis.set(redis_key(session_id), Marshal.dump("answers" => answers))

    response = make_request("/", session_id:)

    expect(JSON.parse(response.body)).to eq({})
  end
end
