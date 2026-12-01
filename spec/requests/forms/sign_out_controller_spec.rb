require "rails_helper"

RSpec.describe Forms::SignOutController, :capture_logging do
  let(:form) { build :form_document, :with_support, form_id: 2, steps:, start_page: 1, available_languages: %w[en cy], save_and_return: }
  let(:steps) do
    [
      build(:question_step, :with_text_settings, id: 1, next_step_id: 2),
      build(:question_step, :with_text_settings, id: 2),
    ]
  end
  let(:save_and_return) { "enabled" }
  let(:mode) { "preview-draft" }
  let(:locale) { nil }
  let(:authenticated_at) { Time.current.to_i }
  let(:auth_session) { { "sub" => "user-sub-123", "email" => "test@example.com", "token" => "id-token", "authenticated_at" => authenticated_at } }
  let(:answers) do
    {
      "1" => { "text" => "answer 1" },
      "2" => { "text" => "answer 2" },
    }
  end

  let(:req_headers) { { "Accept" => "application/json" } }
  let(:store) { { "answers" => { form.form_id.to_s => answers }, "auth" => auth_session }.compact.with_indifferent_access }
  let(:auth_service) { AuthService.new(store) }

  before do
    language_suffix = "?language=#{locale}" if locale == :cy
    ActiveResource::HttpMock.respond_to do |mock|
      mock.get "/api/v2/forms/#{form.form_id}/draft#{language_suffix}", req_headers, form.to_json, 200
    end

    allow(Flow::Context).to receive(:new).and_wrap_original do |original_method, *args|
      original_method.call(form: args[0][:form], form_document: args[0][:form_document], store:)
    end
    allow(auth_service).to receive(:logout_redirect_uri).and_return("http://example.com/one-login-mock/logout")
    allow(AuthService).to receive(:new).and_return auth_service
    allow(SendProgressSavedEmailJob).to receive(:perform_later)
  end

  describe "POST #sign_out" do
    context "when there is no One Login token in the session" do
      let(:auth_session) { nil }

      before do
        post sign_out_path(mode:, form_id: form.form_id, form_slug: form.form_slug, locale:)
      end

      it "redirects to the GOV.UK One Login signed out page" do
        expect(response).to redirect_to(GovukOneLogin.signed_out_url)
      end

      it "does not redirect to the GOV.UK One Login logout endpoint" do
        expect(auth_service).not_to have_received(:logout_redirect_uri)
      end

      context "when the locale is not the default locale" do
        let(:locale) { :cy }

        it "redirects to the GOV.UK One Login signed out page in that language" do
          expect(response).to redirect_to("#{GovukOneLogin.signed_out_url}?lng=cy")
        end
      end
    end

    context "when the One Login session has expired but the token is still in the session" do
      let(:authenticated_at) { 0 }

      before do
        post sign_out_path(mode:, form_id: form.form_id, form_slug: form.form_slug, locale:)
      end

      it "redirects to the GOV.UK One Login logout endpoint" do
        expect(response).to redirect_to("http://example.com/one-login-mock/logout")
      end
    end

    context "when the user is logged in" do
      context "when save and return is disabled on the form" do
        let(:save_and_return) { "disabled" }

        before do
          IncompleteSubmission.create!(
            user_id: "user-sub-123",
            form_id: form.form_id,
            answers: { "1" => { "text" => "previous answer" } },
            submission_uuid: SecureRandom.uuid,
            mode:,
          )
          post sign_out_path(mode:, form_id: form.form_id, form_slug: form.form_slug, locale:)
        end

        it "redirects to the GOV.UK One Login logout endpoint" do
          expect(response).to redirect_to("http://example.com/one-login-mock/logout")
        end
      end

      context "when the user does not have saved answers for the form" do
        before do
          post sign_out_path(mode:, form_id: form.form_id, form_slug: form.form_slug, locale:)
        end

        it "redirects to the GOV.UK One Login logout endpoint" do
          expect(response).to redirect_to("http://example.com/one-login-mock/logout")
        end

        it "asks GOV.UK One Login to send the user back to the logged out route" do
          expect(auth_service)
            .to have_received(:logout_redirect_uri)
            .with a_string_starting_with(omniauth_logged_out_url)
        end

        it "logs the logging_out_of_one_login event with the form_id" do
          expect(log_lines).to include(a_hash_including("event" => "logging_out_of_one_login", "form_id" => form.form_id.to_s))
        end

        it "stores the return from one login params in the session" do
          expect(store["return_from_one_login"]).to eq({
            "return_to" => "signed_out",
            "last_form_id" => form.form_id,
            "last_form_slug" => form.form_slug,
            "last_mode" => mode,
            "last_locale" => nil,
          })
        end

        context "when the locale is not the default locale" do
          let(:locale) { :cy }

          it "stores the locale in the session" do
            expect(store["return_from_one_login"]["last_locale"]).to eq "cy"
          end
        end
      end

      context "when the user has saved answers but has not loaded them in this session" do
        let(:answers) { nil }

        before do
          IncompleteSubmission.create!(
            user_id: "user-sub-123",
            form_id: form.form_id,
            answers: { "1" => { "text" => "previous answer" } },
            submission_uuid: SecureRandom.uuid,
            mode:,
          )
          post sign_out_path(mode:, form_id: form.form_id, form_slug: form.form_slug, locale:)
        end

        it "redirects to the GOV.UK One Login logout endpoint" do
          expect(response).to redirect_to("http://example.com/one-login-mock/logout")
        end
      end

      context "when the user's answers have not changed since they last saved" do
        before do
          IncompleteSubmission.create!(
            user_id: "user-sub-123",
            form_id: form.form_id,
            answers:,
            submission_uuid: SecureRandom.uuid,
            mode:,
          )
          post sign_out_path(mode:, form_id: form.form_id, form_slug: form.form_slug, locale:)
        end

        it "redirects to the GOV.UK One Login logout endpoint" do
          expect(response).to redirect_to("http://example.com/one-login-mock/logout")
        end
      end

      context "when the user has changed their answers since they last saved" do
        before do
          IncompleteSubmission.create!(
            user_id: "user-sub-123",
            form_id: form.form_id,
            answers: { "1" => { "text" => "previous answer" } },
            submission_uuid: SecureRandom.uuid,
            mode:,
            updated_at: Time.zone.local(2026, 5, 6, 12, 32),
          )
          post sign_out_path(mode:, form_id: form.form_id, form_slug: form.form_slug, locale:)
        end

        it "redirects to the page asking if they want to replace their saved answers" do
          expect(response).to redirect_to(sign_out_confirmation_path(form_id: form.form_id, form_slug: form.form_slug, mode:))
        end

        it "does not sign the user out" do
          expect(auth_service).not_to have_received(:logout_redirect_uri)
        end

        context "when the form is in Welsh" do
          let(:locale) { :cy }

          it "redirects to the Welsh version of the page" do
            expect(response).to redirect_to(sign_out_confirmation_path(form_id: form.form_id, form_slug: form.form_slug, mode:, locale: :cy))
          end
        end
      end
    end
  end

  describe "GET #show_confirm" do
    context "when there is no One Login token in the session" do
      let(:auth_session) { nil }

      before do
        get sign_out_confirmation_path(mode:, form_id: form.form_id, form_slug: form.form_slug)
      end

      it "returns the user to the page after the last answered question" do
        expect(response).to redirect_to(check_your_answers_path(form_id: form.form_id, form_slug: form.form_slug, mode:))
      end

      it "does not sign the user out" do
        expect(auth_service).not_to have_received(:logout_redirect_uri)
      end
    end

    context "when the One Login session has expired but the token is still in the session" do
      let(:authenticated_at) { 0 }

      before do
        get sign_out_confirmation_path(mode:, form_id: form.form_id, form_slug: form.form_slug)
      end

      it "returns the user to the page after the last answered question" do
        expect(response).to redirect_to(check_your_answers_path(form_id: form.form_id, form_slug: form.form_slug, mode:))
      end

      it "does not sign the user out" do
        expect(auth_service).not_to have_received(:logout_redirect_uri)
      end
    end

    context "when the user is logged in" do
      context "when save and return is disabled on the form" do
        let(:save_and_return) { "disabled" }

        before do
          IncompleteSubmission.create!(
            user_id: "user-sub-123",
            form_id: form.form_id,
            answers: { "1" => { "text" => "previous answer" } },
            submission_uuid: SecureRandom.uuid,
            mode:,
          )
          get sign_out_confirmation_path(mode:, form_id: form.form_id, form_slug: form.form_slug)
        end

        it "returns the user to the page after the last answered question" do
          expect(response).to redirect_to(check_your_answers_path(form_id: form.form_id, form_slug: form.form_slug, mode:))
        end
      end

      context "when the user does not have saved answers for the form" do
        before do
          get sign_out_confirmation_path(mode:, form_id: form.form_id, form_slug: form.form_slug)
        end

        it "returns the user to the page after the last answered question" do
          expect(response).to redirect_to(check_your_answers_path(form_id: form.form_id, form_slug: form.form_slug, mode:))
        end
      end

      context "when the user's answers have not changed since they last saved" do
        before do
          IncompleteSubmission.create!(
            user_id: "user-sub-123",
            form_id: form.form_id,
            answers:,
            submission_uuid: SecureRandom.uuid,
            mode:,
          )
          get sign_out_confirmation_path(mode:, form_id: form.form_id, form_slug: form.form_slug)
        end

        it "returns the user to the page after the last answered question" do
          expect(response).to redirect_to(check_your_answers_path(form_id: form.form_id, form_slug: form.form_slug, mode:))
        end
      end

      context "when the user has changed their answers since they last saved" do
        before do
          IncompleteSubmission.create!(
            user_id: "user-sub-123",
            form_id: form.form_id,
            answers: { "1" => { "text" => "previous answer" } },
            submission_uuid: SecureRandom.uuid,
            mode:,
            updated_at: Time.zone.local(2026, 5, 6, 12, 32),
          )
          get sign_out_confirmation_path(mode:, form_id: form.form_id, form_slug: form.form_slug, locale:)
        end

        it "renders a page asking if they want to replace their saved answers" do
          expect(response).to have_http_status :ok
          expect(response).to render_template :confirm
        end

        it "does not sign the user out" do
          expect(auth_service).not_to have_received(:logout_redirect_uri)
        end

        it "shows when the answers were last saved" do
          expect(response.body).to include("You last saved this form at 12:32pm on 6 May 2026.")
        end

        it "assigns a back link to the page after the last answered question" do
          expect(assigns(:back_link)).to eq check_your_answers_path(form_id: form.form_id, form_slug: form.form_slug, mode:)
        end

        it "links to the Welsh version of the page in the language switcher" do
          expect(response.body).to include(sign_out_confirmation_path(form_id: form.form_id, form_slug: form.form_slug, mode:, locale: :cy))
        end

        context "when the form is in Welsh" do
          let(:locale) { :cy }

          it "renders the page in Welsh" do
            expect(response).to have_http_status :ok
            expect(response.body).to include("Rydych wedi arbed y ffurflen hon ddiwethaf ar 12:32pm ar 6 Mai 2026.")
          end
        end
      end
    end
  end

  describe "POST #confirm" do
    context "when there is no One Login token in the session" do
      let(:auth_session) { nil }

      before do
        post confirm_sign_out_path(mode:, form_id: form.form_id, form_slug: form.form_slug)
      end

      it "redirects to the GOV.UK One Login signed out page" do
        expect(response).to redirect_to(GovukOneLogin.signed_out_url)
      end

      it "does not redirect to the GOV.UK One Login logout endpoint" do
        expect(auth_service).not_to have_received(:logout_redirect_uri)
      end
    end

    context "when the One Login session has expired but the token is still in the session" do
      let(:authenticated_at) { 0 }

      before do
        post confirm_sign_out_path(mode:, form_id: form.form_id, form_slug: form.form_slug)
      end

      it "redirects to the GOV.UK One Login logout endpoint" do
        expect(response).to redirect_to("http://example.com/one-login-mock/logout")
      end
    end

    context "when the user is logged in" do
      context "when save and return is disabled on the form" do
        let(:save_and_return) { "disabled" }

        before do
          post confirm_sign_out_path(mode:, form_id: form.form_id, form_slug: form.form_slug)
        end

        it "redirects to the GOV.UK One Login logout endpoint" do
          expect(response).to redirect_to("http://example.com/one-login-mock/logout")
        end
      end

      context "when the user does not have saved answers for the form" do
        context "with invalid params" do
          before do
            post confirm_sign_out_path(mode:, form_id: form.form_id, form_slug: form.form_slug)
          end

          it "redirects to the GOV.UK One Login logout endpoint" do
            expect(response).to redirect_to("http://example.com/one-login-mock/logout")
          end
        end
      end

      context "when the user already has saved answers for the form" do
        before do
          IncompleteSubmission.create!(
            user_id: "user-sub-123",
            form_id: form.form_id,
            answers: { "1" => { "text" => "previous answer" } },
            submission_uuid: SecureRandom.uuid,
            mode:,
            updated_at: Time.zone.local(2026, 5, 6, 12, 32),
          )
        end

        context "with invalid params" do
          before do
            post confirm_sign_out_path(mode:, form_id: form.form_id, form_slug: form.form_slug, locale:)
          end

          it "renders a page asking if they want to replace their saved answers" do
            expect(response).to render_template :confirm
            expect(response).to have_http_status :unprocessable_content
          end

          it "shows when the answers were last saved" do
            expect(response.body).to include("You last saved this form at 12:32pm on 6 May 2026.")
          end

          context "when the form is in Welsh" do
            let(:locale) { :cy }

            it "shows when the answers were last saved in Welsh" do
              expect(response.body).to include("Rydych wedi arbed y ffurflen hon ddiwethaf ar 12:32pm ar 6 Mai 2026.")
            end
          end

          it "shows an error message" do
            expect(response.body).to include(I18n.t("activemodel.errors.models.sign_out_options_input.attributes.sign_out_options.blank"))
          end
        end

        context "with a choice that is not one of the options" do
          before do
            post confirm_sign_out_path(mode:, form_id: form.form_id, form_slug: form.form_slug), params: { sign_out_options_input: { sign_out_options: "invalid" } }
          end

          it "renders the page again with an error message" do
            expect(response).to render_template :confirm
            expect(response).to have_http_status :unprocessable_content
            expect(response.body).to include(I18n.t("activemodel.errors.models.sign_out_options_input.attributes.sign_out_options.inclusion"))
          end
        end

        context "with valid params" do
          let(:params) do
            { sign_out_options_input: { sign_out_options: sign_out_option } }
          end

          before do
            post confirm_sign_out_path(mode:, form_id: form.form_id, form_slug: form.form_slug), params:
          end

          context "when the user chooses to overwrite the saved version" do
            let(:sign_out_option) { "overwrite" }

            it "overwrites the saved answers" do
              incomplete_submission = IncompleteSubmission.find_by(user_id: "user-sub-123", form_id: form.form_id)

              expect(incomplete_submission.answers).to eq answers
            end

            it "redirects to the progress saved page, which has a sign out button" do
              expect(response).to redirect_to(progress_saved_path(form_id: form.form_id, form_slug: form.form_slug, mode:))
            end
          end

          context "when the user chooses to continue filling in the form" do
            let(:sign_out_option) { "continue_filling_in" }

            it "does not overwrite the saved answers" do
              incomplete_submission = IncompleteSubmission.find_by(user_id: "user-sub-123", form_id: form.form_id)

              expect(incomplete_submission.answers).to eq("1" => { "text" => "previous answer" })
            end

            it "returns the user to the page after the last answered question" do
              expect(response).to redirect_to(check_your_answers_path(form_id: form.form_id, form_slug: form.form_slug, mode:))
            end

            context "when no questions have been answered" do
              let(:answers) { {} }

              it "returns the user to the first question" do
                expect(response).to redirect_to(form_step_path(form.form_id, form.form_slug, 1, mode:))
              end
            end

            context "when the last answered question is repeatable" do
              let(:steps) do
                [
                  build(:question_step, :with_text_settings, :with_repeatable, id: 1, next_step_id: 2),
                  build(:question_step, :with_text_settings, id: 2),
                ]
              end
              let(:answers) { { "1" => [{ "text" => "answer 1" }] } }

              it "returns the user to the add another answer page" do
                expect(response).to redirect_to(add_another_answer_path(form_id: form.form_id, form_slug: form.form_slug, step_slug: 1, mode:))
              end
            end

            context "when the last answered question routes to an exit page" do
              let(:exit_page) { build(:exit_page) }
              let(:steps) do
                [
                  build(:selection_question_step, :with_exit_page, id: 1, next_step_id: 2, exit_page:),
                  build(:question_step, :with_text_settings, id: 2),
                ]
              end
              let(:answers) { { "1" => { "selection" => "Option 1" } } }

              it "returns the user to the exit page" do
                expect(response).to redirect_to(exit_page_path(form_id: form.form_id, form_slug: form.form_slug, step_slug: 1, exit_page_id: exit_page.id, mode:))
              end
            end
          end

          context "when the user chooses to sign out without saving" do
            let(:sign_out_option) { "sign_out_without_saving" }

            it "does not overwrite the saved answers" do
              incomplete_submission = IncompleteSubmission.find_by(user_id: "user-sub-123", form_id: form.form_id)

              expect(incomplete_submission.answers).to eq("1" => { "text" => "previous answer" })
            end

            it "redirects to the GOV.UK One Login logout endpoint" do
              expect(response).to redirect_to("http://example.com/one-login-mock/logout")
            end
          end
        end
      end
    end
  end
end
