require "action_dispatch/middleware/session/cache_store"

# Rails' CacheStore, with a check that redis-session-store had and CacheStore
# doesn't.
class SessionCacheStore < ActionDispatch::Session::CacheStore
  PRIVATE_SESSION_ID = /\A\d+::/

  # The session cookie holds a public session id, and the session is stored
  # under its private id: "2::" followed by the SHA-256 of the public id.
  # CacheStore also looks a session up under the id from the cookie, in case
  # it was saved before session ids were hashed.
  #
  # So a cookie holding someone's private id would load their session. We log
  # that SHA-256 with every request, as session_id_hash, so anyone who can see
  # the logs could take over a session, including its GOV.UK One Login token.
  # A cookie holding a private id gets a new, empty session instead.
  def find_session(req, sid)
    sid = nil if sid && PRIVATE_SESSION_ID.match?(sid.public_id)

    super(req, sid)
  end
end
