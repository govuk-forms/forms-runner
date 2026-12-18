require "active_support/cache/redis_cache_store"

# The Redis cache that SessionCacheStore keeps form fillers' sessions in.
class SessionCache < ActiveSupport::Cache::RedisCacheStore
  TTL = 20.hours

  # TODO: remove these, and migrate_redis_session_store_session, once sessions
  # written by redis-session-store have expired: 20 hours after this change is
  # deployed to production.
  REDIS_SESSION_STORE_PREFIX = "session:".freeze
  CACHE_STORE_PREFIX = "_session_id:".freeze
  PRIVATE_ID_PREFIX = "2::".freeze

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

  # RedisCacheStore treats every Redis error as a cache miss, or a dropped
  # write, so that a cache can't take an app down. That's wrong for sessions.
  # If a read timed out, the form filler would be given a new session and lose
  # their answers, even though the old session is still in Redis. If a write
  # failed, we'd carry on as though the answer had been saved.
  #
  # So we only do that when we can't connect to Redis at all, which is the only
  # case redis-session-store handled. The form filler gets a new, empty session
  # and we log and report the error. Any other error is raised, so the request
  # fails and can be retried with the session intact.
  #
  # We can't rely on RedisCacheStore's default error handler: it only logs if
  # ActiveSupport::Cache::Store.logger is set, which it isn't, and only reports
  # to Sentry if Sentry's Rails error subscriber is registered, which it isn't.
  ERROR_HANDLER = lambda do |method:, exception:, **|
    raise exception unless exception.is_a?(Redis::CannotConnectError)

    Rails.logger.warn "Unable to connect to Redis session store", { method:, exception: exception.class.name }
    Sentry.capture_exception(exception)
  end

  def initialize(url:)
    super(url:, namespace: "session", serializer: JsonSerializer, error_handler: ERROR_HANDLER)
  end

  # CacheStore writes every session with `expires_in: expire_after`. We don't
  # set expire_after, because it would also give the session cookie an expiry
  # date, and our cookies page says the cookie expires when the browser is
  # closed. So the 20 hour limit is applied to the Redis key here instead.
  def write(name, value, options = nil)
    super(name, value, { **options.to_h, expires_in: TTL })
  end

  def read(name, options = nil)
    super || migrate_redis_session_store_session(name)
  end

private

  # redis-session-store kept each session as JSON under "session:<private id>".
  # CacheStore looks for "_session_id:<private id>" instead, so without this
  # anyone part way through a form when we deploy would lose their answers.
  #
  # We move the session to the new key rather than only reading it, because
  # CacheStore won't save changes to a session unless its key exists. Deleting
  # the old key also means it can't bring back a session after sign out.
  def migrate_redis_session_store_session(name)
    return unless name.is_a?(String) && name.start_with?(CACHE_STORE_PREFIX + PRIVATE_ID_PREFIX)

    old_key = REDIS_SESSION_STORE_PREFIX + name.delete_prefix(CACHE_STORE_PREFIX)

    payload, _deleted = failsafe(:read_entry) do
      redis.then do |connection|
        connection.multi do |transaction|
          transaction.get(old_key)
          transaction.del(old_key)
        end
      end
    end
    return if payload.nil?

    session = JSON.parse(payload)
    write(name, session)
    session
  end
end
