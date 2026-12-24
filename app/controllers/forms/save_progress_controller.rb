module Forms
  class SaveProgressController < BaseController
    include NextStepPaths

    before_action :redirect_if_save_and_return_disabled

    def new
      @back_link = back_link

      return render_signed_in if auth_service.logged_in?

      store_save_progress_return_params
    end

    def sign_in_again
      return redirect_to(save_progress_path(current_context.form.id, current_context.form.form_slug)) if auth_service.logged_in?

      @back_link = back_link
      @sign_in_again = true
      store_save_progress_return_params
      render :new
    end

    def after_sign_in
      unless auth_service.logged_in? && auth_service.return_to == Store::ReturnFromOneLoginStore::RETURN_TO_VALUES[:save_progress]
        return redirect_to(save_progress_path(current_context.form.id, current_context.form.form_slug))
      end

      auth_service.clear_return_from_one_login

      return redirect_to(show_overwrite_saved_progress_path(current_context.form.id, current_context.form.form_slug)) if find_saved_progress

      save_progress_and_redirect
    end

    def create
      return redirect_to(save_progress_path(current_context.form.id, current_context.form.form_slug)) unless auth_service.logged_in?

      @continue_with_one_login_input = ContinueWithOneLoginInput.new(continue_with_one_login_input_params)
      return render_signed_in(status: :unprocessable_content) unless @continue_with_one_login_input.valid?

      return sign_out_and_sign_in_again unless @continue_with_one_login_input.continue?

      return redirect_to(show_overwrite_saved_progress_path(current_context.form.id, current_context.form.form_slug)) if find_saved_progress

      save_progress_and_redirect
    end

    def show_overwrite
      return redirect_to(save_progress_path(current_context.form.id, current_context.form.form_slug)) unless auth_service.logged_in?

      saved = find_saved_progress
      return redirect_to(save_progress_path(current_context.form.id, current_context.form.form_slug)) unless saved

      render_already_saved(saved)
    end

    def overwrite
      return redirect_to(save_progress_path(current_context.form.id, current_context.form.form_slug)) unless auth_service.logged_in?

      @already_saved_input = AlreadySavedInput.new(already_saved_input_params)
      unless @already_saved_input.valid?
        return render_already_saved(find_saved_progress, status: :unprocessable_content)
      end

      return redirect_to(continue_path) if @already_saved_input.keep_saved?

      save_progress_and_redirect
    end

    def show
      saved = find_saved_progress
      return redirect_to(save_progress_path(current_context.form.id, current_context.form.form_slug)) unless saved

      @one_login_email = auth_service.email
      @deletion_date = saved.updated_at + 30.days
      @continue_path = continue_path
    end

  private

    def back_link
      back_link_params = session[:save_progress_back_link]
      return continue_path if back_link_params.blank?
      return back_link_params if back_link_params.is_a?(String)

      back_link_params = back_link_params.symbolize_keys
      return continue_path unless back_link_for_current_form?(back_link_params)

      url_for(back_link_params.merge(only_path: true))
    end

    def back_link_for_current_form?(back_link_params)
      back_link_params[:form_id].to_s == current_context.form.id.to_s && back_link_params[:mode].to_s == mode.to_s
    end

    def render_already_saved(saved, status: :ok)
      @back_link = back_link
      @already_saved_input ||= AlreadySavedInput.new
      @last_saved_at = saved.updated_at
      render :already_saved, status:
    end

    def already_saved_input_params
      params.fetch(:already_saved_input, ActionController::Parameters.new).permit(:already_saved)
    end

    def store_save_progress_return_params
      auth_service.store_return_params(
        form: current_context.form,
        mode:,
        locale: locale_param,
        return_to: Store::ReturnFromOneLoginStore::RETURN_TO_VALUES[:save_progress],
      )
    end

    def sign_out_and_sign_in_again
      auth_service.store_return_params(
        form: current_context.form,
        mode:,
        locale: locale_param,
        return_to: Store::ReturnFromOneLoginStore::RETURN_TO_VALUES[:sign_in_again_to_save],
      )

      EventLogger.log({ event: "sign_in_with_different_one_login_to_save" })
      redirect_to auth_service.logout_redirect_uri(omniauth_logged_out_url), allow_other_host: true
    end

    def render_signed_in(status: :ok)
      @back_link = back_link
      @one_login_email = auth_service.email
      @continue_with_one_login_input ||= ContinueWithOneLoginInput.new
      render :signed_in, status:
    end

    def continue_with_one_login_input_params
      params.fetch(:continue_with_one_login_input, ActionController::Parameters.new).permit(:continue_with_this_one_login)
    end

    def save_progress_and_redirect
      SaveFormProgressService.new(current_context:, user_id: auth_service.sub, mode:, email: auth_service.email).save!

      redirect_to progress_saved_path(current_context.form.id, current_context.form.form_slug)
    end

    def find_saved_progress
      IncompleteSubmission.find_by(user_id: auth_service.sub, form_id: current_context.form.id, mode: mode.to_s)
    end

    def redirect_if_save_and_return_disabled
      return if current_context.form.save_and_return_enabled?

      redirect_to form_step_path(current_context.form.id, current_context.form.form_slug, current_context.next_step_slug)
    end
  end
end
