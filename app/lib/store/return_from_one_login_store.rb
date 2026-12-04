module Store
  class ReturnFromOneLoginStore
    class MissingReturnParamsError < StandardError
      def initialize(message = "Return from One Login parameters are missing from the session")
        super(message)
      end
    end

    RETURN_FROM_ONE_LOGIN_KEY = "return_from_one_login".freeze
    RETURN_TO_KEY = "return_to".freeze
    LAST_FORM_ID_KEY = "last_form_id".freeze
    LAST_FORM_SLUG_KEY = "last_form_slug".freeze
    LAST_MODE_KEY = "last_mode".freeze
    LAST_LOCALE_KEY = "last_locale".freeze

    RETURN_TO_VALUES = {
      copy_of_answers: "copy_of_answers",
      save_progress: "save_progress",
      continue_saved_form: "continue_saved_form",
      signed_out: "signed_out",
      sign_in_again_to_save: "sign_in_again_to_save",
      sign_in_again_to_continue_saved_form: "sign_in_again_to_continue_saved_form",
    }.freeze

    def initialize(store)
      @store = store
    end

    def store_return_params(return_to:, locale:, form:, mode:)
      @store[RETURN_FROM_ONE_LOGIN_KEY] = {}
      @store[RETURN_FROM_ONE_LOGIN_KEY][RETURN_TO_KEY] = return_to
      @store[RETURN_FROM_ONE_LOGIN_KEY][LAST_LOCALE_KEY] = locale
      @store[RETURN_FROM_ONE_LOGIN_KEY][LAST_FORM_ID_KEY] = form.id
      @store[RETURN_FROM_ONE_LOGIN_KEY][LAST_FORM_SLUG_KEY] = form.form_slug
      @store[RETURN_FROM_ONE_LOGIN_KEY][LAST_MODE_KEY] = mode.to_s
    end

    def return_to
      @store.dig(RETURN_FROM_ONE_LOGIN_KEY, RETURN_TO_KEY)
    end

    def clear_return_from_one_login
      @store.delete(RETURN_FROM_ONE_LOGIN_KEY)
    end

    def form_path_params
      raise MissingReturnParamsError if @store[RETURN_FROM_ONE_LOGIN_KEY].blank?

      {
        mode: @store[RETURN_FROM_ONE_LOGIN_KEY][LAST_MODE_KEY],
        form_id: @store[RETURN_FROM_ONE_LOGIN_KEY][LAST_FORM_ID_KEY],
        form_slug: @store[RETURN_FROM_ONE_LOGIN_KEY][LAST_FORM_SLUG_KEY],
        locale: @store[RETURN_FROM_ONE_LOGIN_KEY][LAST_LOCALE_KEY],
      }
    end

    def form_id
      raise MissingReturnParamsError if @store[RETURN_FROM_ONE_LOGIN_KEY].blank?

      @store.dig(RETURN_FROM_ONE_LOGIN_KEY, LAST_FORM_ID_KEY)
    end

    def last_locale
      raise MissingReturnParamsError if @store[RETURN_FROM_ONE_LOGIN_KEY].blank?

      @store.dig(RETURN_FROM_ONE_LOGIN_KEY, LAST_LOCALE_KEY)
    end

    def last_mode
      raise MissingReturnParamsError if @store[RETURN_FROM_ONE_LOGIN_KEY].blank?

      Mode.new(@store.dig(RETURN_FROM_ONE_LOGIN_KEY, LAST_MODE_KEY))
    end
  end
end
