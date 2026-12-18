require "active_support/cache/redis_cache_store"

# The Redis cache that ActionDispatch::Session::CacheStore keeps form fillers'
# sessions in.
#
# If Redis is unavailable, reads miss and writes are dropped, so the form
# filler gets a new, empty session. RedisCacheStore's default error handler
# logs this and reports it to Sentry.
class SessionCache < ActiveSupport::Cache::RedisCacheStore
  TTL = 20.hours

  # Store sessions as JSON rather than with Marshal, so that loading a session
  # can only ever produce plain hashes, arrays, strings, numbers, booleans and
  # nil. Keys always come back as strings.
  module JsonSerializer
    def self.dump(value)
      JSON.generate(value)
    end

    def self.load(payload)
      JSON.parse(payload)
    end
  end

  def initialize(url:)
    super(url:, namespace: "session", serializer: JsonSerializer)
  end

  # CacheStore writes every session with `expires_in: expire_after`. We don't
  # set expire_after, because it would also give the session cookie an expiry
  # date, and our cookies page says the cookie expires when the browser is
  # closed. So the 20 hour limit is applied to the Redis key here instead.
  def write(name, value, options = nil)
    super(name, value, { **options.to_h, expires_in: TTL })
  end
end
