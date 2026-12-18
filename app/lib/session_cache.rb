require "active_support/cache/redis_cache_store"

# The Redis cache that SessionCacheStore keeps form fillers' sessions in.
class SessionCache < ActiveSupport::Cache::RedisCacheStore
  TTL = 20.hours

  # Stores sessions as plain JSON, as redis-session-store did, so that loading
  # one can't run code. Setting a serializer isn't enough: Rails would still wrap
  # the JSON in its own format, which can use Marshal and fails on non-ASCII text.
  module JsonCoder
    # Nested keys load as strings, but the One Login gem sets them as symbols.
    # json 3 raises an error if a hash has both.
    def self.dump(entry)
      JSON.generate(entry.value.deep_stringify_keys)
    end

    def self.load(payload)
      ActiveSupport::Cache::Entry.new(JSON.parse(payload))
    rescue JSON::ParserError
      # Treated as a cache miss, so the form filler gets a new session
      raise ActiveSupport::Cache::DeserializationError
    end
  end

  def initialize(url:)
    super(url:, namespace: "session", coder: JsonCoder)
  end

  # We set the expiry here because CacheStore's expire_after would also apply to
  # the cookie, which our cookies page says expires when the browser is closed.
  def write(name, value, options = nil)
    super(name, value, { **options.to_h, expires_in: TTL })
  end
end
