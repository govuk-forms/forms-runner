require "rails_helper"

RSpec.describe SessionCacheStore do
  include_context "with the Redis session store"

  # The private id is "2::" followed by the SHA-256 of the public id: the
  # session_id_hash we log with every request.
  context "when the session cookie holds another session's private id" do
    let(:victim_session_id) { session_id_from(make_request("/save")) }
    let(:victims_private_id) { private_id(victim_session_id) }

    it "does not load that session" do
      response = make_request("/", session_id: victims_private_id)

      expect(JSON.parse(response.body)).to eq({})
    end

    it "starts a new session" do
      response = make_request("/", session_id: victims_private_id)

      expect(session_id_from(response)).not_to eq victims_private_id
    end

    it "leaves that session in place" do
      make_request("/reset", session_id: victims_private_id)

      response = make_request("/", session_id: victim_session_id)

      expect(JSON.parse(response.body)).to eq("answers" => answers, "authenticated_at" => 1_766_000_000)
    end
  end

  context "when the session cookie holds the private id of a session saved by redis-session-store" do
    let(:victim_session_id) { SecureRandom.hex(16) }
    let(:old_key) { "session:#{private_id(victim_session_id)}" }

    before do
      redis.setex(old_key, 1.hour.to_i, { "answers" => answers }.to_json)
    end

    it "does not load or move that session" do
      response = make_request("/", session_id: private_id(victim_session_id))

      expect(JSON.parse(response.body)).to eq({})
      expect(redis.exists?(old_key)).to be true
    end
  end
end
