require "govuk_one_login"

module Users
  class OmniauthController < ApplicationController
    class FailureError < StandardError; end

    rescue_from AuthService::DataMissingError, FailureError do |exception|
      CurrentRequestLoggingAttributes.rescued_exception = [exception.class.name, exception.message]

      Sentry.capture_exception(exception) unless suppress_error?(exception)

      link_url = auth_error_link_url
      locale = auth_service.form_path_params[:locale] || I18n.default_locale
      I18n.with_locale(locale) do
        render "errors/auth_error", locals: { link_url: }, status: :bad_request
      end
    rescue Store::ReturnFromOneLoginStore::MissingReturnParamsError
      render "errors/return_from_one_login_session_missing", status: :bad_request
    end

    def callback
      auth_hash = request.env["omniauth.auth"]
      auth_service.store_auth_details(auth_hash)

      form_path_params = auth_service.form_path_params
      CurrentRequestLoggingAttributes.form_id = form_path_params[:form_id]
      CurrentRequestLoggingAttributes.preview = auth_service.return_from_one_login_store.last_mode.preview?
      EventLogger.log({ event: "logged_in_with_one_login", sign_in_journey: auth_service.return_to })

      redirect_after_sign_in
    rescue Store::ReturnFromOneLoginStore::MissingReturnParamsError => e
      CurrentRequestLoggingAttributes.rescued_exception = [e.class.name, e.message]
      render "errors/return_from_one_login_session_missing", status: :bad_request
    end

    def failure
      error = request.env["omniauth.error"]
      if error.is_a? Exception
        raise FailureError, error.message, cause: error
      else
        raise FailureError, error
      end
    end

    def logged_out
      auth_service.clear_auth_session

      begin
        return_from_one_login_store = auth_service.return_from_one_login_store
        CurrentRequestLoggingAttributes.form_id = return_from_one_login_store.form_id
        CurrentRequestLoggingAttributes.preview = return_from_one_login_store.last_mode.preview?
        locale = return_from_one_login_store.last_locale
      rescue Store::ReturnFromOneLoginStore::MissingReturnParamsError => e
        CurrentRequestLoggingAttributes.rescued_exception = [e.class.name, e.message]
      end

      EventLogger.log({ event: "logged_out_of_one_login" })
      if auth_service.return_to == Store::ReturnFromOneLoginStore::RETURN_TO_VALUES[:sign_in_again_to_save]
        redirect_to save_progress_sign_in_again_path(**auth_service.form_path_params), success: t("banner.success.signed_out", locale:)
      elsif auth_service.return_to == Store::ReturnFromOneLoginStore::RETURN_TO_VALUES[:sign_in_again_to_continue_saved_form]
        redirect_to continue_saved_form_path(**auth_service.form_path_params), success: t("banner.success.signed_out", locale:)
      else
        redirect_to one_login_signed_out_url(locale), allow_other_host: true
      end
    end

  private

    def redirect_after_sign_in
      if auth_service.return_to == Store::ReturnFromOneLoginStore::RETURN_TO_VALUES[:save_progress]
        redirect_to save_progress_after_sign_in_path(**auth_service.form_path_params)
      elsif auth_service.return_to == Store::ReturnFromOneLoginStore::RETURN_TO_VALUES[:continue_saved_form]
        redirect_to continue_saved_form_signed_in_path(**auth_service.form_path_params)
      else # "copy_of_answers" as the default to help avoid regression issues when deploying for current users
        redirect_to check_your_answers_path(**auth_service.form_path_params)
      end
    end

    def auth_error_link_url
      case auth_service.return_to
      when Store::ReturnFromOneLoginStore::RETURN_TO_VALUES[:save_progress]
        save_progress_path(**auth_service.form_path_params)
      when Store::ReturnFromOneLoginStore::RETURN_TO_VALUES[:continue_saved_form]
        continue_saved_form_path(**auth_service.form_path_params)
      else
        copy_of_answers_path(**auth_service.form_path_params)
      end
    end

    def suppress_error?(exception)
      # CallbackStateMismatchError is raised when a request is made to the callback URL without the expected parameters.
      exception.cause&.instance_of?(OmniAuth::GovukOneLogin::CallbackStateMismatchError)
    end

    def one_login_signed_out_url(locale)
      params = locale.present? ? "?lng=#{locale}" : ""
      "#{GovukOneLogin.signed_out_url}#{params}"
    end
  end
end
