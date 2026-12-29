require "action_dispatch/middleware/session/cache_store"

# Rails' CacheStore, with the Redis keys and safeguards of redis-session-store.
class SessionCacheStore < ActionDispatch::Session::CacheStore
  PRIVATE_SESSION_ID = /\A\d+::/

  # Sessions are stored under a private id, which contains a hash of the id in the
  # cookie. CacheStore also accepts a private id as the cookie, and we log the hash
  # as session_id_hash, so without this check our logs could be used to take over
  # a session.
  def find_session(req, sid)
    sid = nil if sid && PRIVATE_SESSION_ID.match?(sid.public_id)

    super(req, sid)
  end

  # Returning false stops Rack replacing the cookie, so the form filler gets their
  # answers back once we can connect to Redis again. It also means that signing
  # out in the meantime doesn't end the session.
  def write_session(req, sid, session, options)
    super
  rescue SessionCache::NotSavedError
    false
  end

private

  # Leaves out CacheStore's "_session_id:" prefix, to keep redis-session-store's
  # keys, so that sessions survive a deploy or rollback. This is a private method
  # in Rails, so could change when we upgrade.
  #
  # CacheStore also looks sessions up by the id in the cookie. We never store them
  # under it, so hash it to keep it out of cache events, which Sentry records.
  def cache_key(id)
    PRIVATE_SESSION_ID.match?(id) ? id : Rack::Session::SessionId.new(id).private_id
  end
end
