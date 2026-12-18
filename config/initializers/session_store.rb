require_relative "../../app/lib/redis_config"
require_relative "../../app/lib/session_cache"
require_relative "../../app/lib/session_cache_store"

redis_url = RedisConfig.redis_url

if redis_url.blank?
  throw StandardError.new "You must configure a session store using REDIS_URL" unless Rails.configuration.try(:unsafe_session_storage)
  Rails.logger.debug "WARNING: Using cookies as session store, insecure\n"
else
  # Don't set expire_after here: see SessionCache#write
  Rails.application.config.session_store SessionCacheStore,
                                         key: "_forms",
                                         cache: SessionCache.new(url: redis_url)

  Rails.logger.debug "Using redis as session store\n"
end
