require "rails_helper"

RSpec.describe SessionCacheStore do
  include_context "with the Redis session store"

  # The private id is "2::" followed by the session_id_hash that we log
  context "when the session cookie holds another session's private id" do
    let(:victim_session_id) { session_id_from(make_request("/save")) }
    let(:victims_private_id) { private_id(victim_session_id) }

    it "does not load that session" do
      response = make_request("/", session_id: victims_private_id)

      expect(JSON.parse(response.body)).to eq({})
    end

    it "leaves that session in place" do
      make_request("/reset", session_id: victims_private_id)

      response = make_request("/", session_id: victim_session_id)

      expect(JSON.parse(response.body)).to eq("answers" => answers, "authenticated_at" => 1_766_000_000)
    end
  end

  context "when Redis cannot be reached" do
    let(:cache) { SessionCache.new(url: "redis://localhost:1/0") }

    it "leaves the session cookie as it was" do
      allow(Rails.logger).to receive(:warn)
      allow(Sentry).to receive(:capture_exception)

      response = make_request("/save", session_id: SecureRandom.hex(16))

      expect(response.status).to eq 200
      expect(response.headers["set-cookie"]).to be_nil
    end

    it "keeps the id in the session cookie out of cache events" do
      allow(Rails.logger).to receive(:warn)
      allow(Sentry).to receive(:capture_exception)
      session_id = SecureRandom.hex(16)
      cache_keys = []
      record_key = ->(*, payload) { cache_keys << payload[:key] }

      ActiveSupport::Notifications.subscribed(record_key, /\Acache_.*\.active_support\z/) do
        make_request("/save", session_id:)
        make_request("/reset", session_id:)
      end

      expect(cache_keys).to include(a_string_including(private_id(session_id)))
      expect(cache_keys).not_to include(a_string_including(session_id))
    end
  end
end
