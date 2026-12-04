require "govuk_one_login"

OmniAuth.config.logger = Rails.logger

private_key_pem = Settings.govuk_one_login.private_key
if private_key_pem
  # decode the private key from base64
  private_key_pem = Base64.decode64(private_key_pem)
  private_key_pem = private_key_pem.gsub('\n', "\n")

  private_key = OpenSSL::PKey::RSA.new(private_key_pem)

  public_key_jwk = JWT::JWK.new(private_key.public_key, use: "sig")
  Rails.application.config.x.one_login.public_key_jwk = public_key_jwk
end

Rails.application.config.middleware.use OmniAuth::Builder do
  provider :govuk_one_login, {
    name: :govuk_one_login,
    client_id: Settings.govuk_one_login.client_id,
    idp_base_url: GovukOneLogin.idp_base_url,
    private_key: private_key,
    redirect_uri: "/auth/govuk_one_login/callback",
    private_key_kid: public_key_jwk&.kid,
    signing_algorithm: "ES256",
    scope: "openid email",
    ui_locales: "en cy",
    vtr: ["Cl.Cm"],
    pkce: true,
    userinfo_claims: [],
  }

  before_request_phase do |env|
    request = ActionDispatch::Request.new(env)
    CurrentRequestLoggingAttributes.request_host = request.host
    CurrentRequestLoggingAttributes.request_id = request.request_id
    CurrentRequestLoggingAttributes.session_id_hash = SessionHasher.new(request).request_to_session_hash

    auth_service = AuthService.new(request.session)
    begin
      return_from_one_login_store = auth_service.return_from_one_login_store
      CurrentRequestLoggingAttributes.form_id = return_from_one_login_store.form_id
      CurrentRequestLoggingAttributes.preview = return_from_one_login_store.last_mode.preview?
    rescue Store::ReturnFromOneLoginStore::MissingReturnParamsError
      # continue if the form_id isn't present in the session - this will raise an error later on
    end

    EventLogger.log({ event: "redirect_to_one_login", sign_in_journey: auth_service.return_to })
  end

  # will call `Users::OmniauthController#failure` if there are any errors during the login process
  on_failure { |env| Users::OmniauthController.action(:failure).call(env) }
end

# Store this globally so we only make a request to the One Login discovery endpoint once as the configuration should not regularly change
Rails.application.config.x.one_login.idp_configuration = OmniAuth::GovukOneLogin::IdpConfiguration.new(idp_base_url: GovukOneLogin.idp_base_url)
