require "action_dispatch/middleware/session/cache_store"

# Rails' CacheStore, with the Redis keys of redis-session-store.
class SessionCacheStore < ActionDispatch::Session::CacheStore
private

  # Leaves out CacheStore's "_session_id:" prefix, to keep redis-session-store's
  # keys, so that sessions survive a deploy or rollback. This is a private method
  # in Rails, so could change when we upgrade.
  def cache_key(id)
    id
  end
end
