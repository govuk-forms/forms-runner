require "govuk_one_login"

module Forms
  class SignOutController < BaseController
    include NextStepPaths

    def sign_out
      return sign_out_of_one_login unless saved_progress_with_unsaved_changes

      redirect_to sign_out_confirmation_path(current_context.form.id, current_context.form.form_slug)
    end

    def show_confirm
      saved = saved_progress_with_unsaved_changes
      return redirect_to(continue_path) unless saved

      @sign_out_options_input = SignOutOptionsInput.new
      @last_saved_at = saved.updated_at
      @back_link = continue_path
      render :confirm
    end

    def confirm
      return sign_out_of_one_login unless auth_service.logged_in? && current_context.form.save_and_return_enabled?

      @sign_out_options_input = SignOutOptionsInput.new(sign_out_options_input_params)

      unless @sign_out_options_input.valid?
        saved = find_saved_progress
        return sign_out_of_one_login unless saved

        @last_saved_at = saved.updated_at
        @back_link = continue_path
        return render :confirm, status: :unprocessable_content
      end

      return redirect_to(continue_path) if @sign_out_options_input.continue_filling_in?

      return sign_out_of_one_login if @sign_out_options_input.sign_out_without_saving?

      SaveFormProgressService.new(current_context:, user_id: auth_service.sub, mode:, email: auth_service.email).save!
      redirect_to progress_saved_path(current_context.form.id, current_context.form.form_slug)
    end

  private

    def sign_out_of_one_login
      return redirect_to one_login_signed_out_url, allow_other_host: true unless auth_service.token_present?

      auth_service.store_return_params(
        form: current_context.form,
        mode:,
        locale: locale_param,
        return_to: Store::ReturnFromOneLoginStore::RETURN_TO_VALUES[:signed_out],
      )

      EventLogger.log({ event: "logging_out_of_one_login" })
      redirect_to auth_service.logout_redirect_uri(omniauth_logged_out_url), allow_other_host: true
    end

    def one_login_signed_out_url
      params = locale_param.present? ? "?lng=#{locale_param}" : ""
      "#{GovukOneLogin.signed_out_url}#{params}"
    end

    def saved_progress_with_unsaved_changes
      return unless auth_service.logged_in? && current_context.form.save_and_return_enabled?

      saved = find_saved_progress
      saved if saved && unsaved_changes?(saved)
    end

    def find_saved_progress
      IncompleteSubmission.find_by(user_id: auth_service.sub, form_id: current_context.form.id, mode: mode.to_s)
    end

    def unsaved_changes?(saved)
      return false if current_context.starting_new_form?

      saved.answers.as_json != current_context.answers.as_json
    end

    def sign_out_options_input_params
      params.fetch(:sign_out_options_input, ActionController::Parameters.new).permit(:sign_out_options)
    end
  end
end
