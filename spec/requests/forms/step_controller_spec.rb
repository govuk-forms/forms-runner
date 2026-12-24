require "rails_helper"

# rubocop:disable RSpec/AnyInstance
RSpec.describe Forms::StepController, :capture_logging, type: :request do
  let(:timestamp_of_request) { Time.utc(2022, 12, 14, 10, 0o0, 0o0) }

  let(:send_copy_of_answers) { "enabled" }
  let(:save_and_return) { "disabled" }
  let(:form_data) do
    build(:form_document, :with_support,
          form_id: 2,
          start_page: first_step_id,
          privacy_policy_url: "http://www.example.gov.uk/privacy_policy",
          what_happens_next_markdown: "Good things come to those that wait",
          declaration_markdown: "agree to the declaration",
          available_languages:,
          send_copy_of_answers:,
          save_and_return:,
          steps: steps_data)
  end

  let(:first_step_id) { 1 }
  let(:first_step_in_form) do
    build :question_step, :with_text_settings,
          id: first_step_id,
          next_step_id: 2,
          is_optional: false
  end

  let(:second_step_in_form) do
    build :question_step, :with_text_settings,
          id: 2,
          is_optional:
  end

  let(:step_with_routing) do
    build :selection_question_step,
          id: first_step_id,
          next_step_id: 2,
          routing_conditions: [build(:condition_resource, id: 1, routing_page_id: 1, check_page_id: 1, goto_page_id: 3, answer_value: "Option 1", validation_errors:)],
          is_optional: false
  end

  let(:steps_data) { [first_step_in_form, second_step_in_form] }

  let(:is_optional) { false }

  let(:available_languages) { %w[en] }

  let(:req_headers) { { "Accept" => "application/json" } }

  let(:api_url_suffix) { "/live" }
  let(:mode) { "form" }

  before do
    ActiveResource::HttpMock.respond_to do |mock|
      mock.get "/api/v2/forms/2#{api_url_suffix}", req_headers, form_data.to_json, 200
    end

    allow(FeatureService).to receive(:enabled?).with("filler_answer_email_enabled").and_return(true)
  end

  context "when setting logging context" do
    let(:step_id) { 101 }
    let(:form_data) do
      build(:form_document, :with_support,
            id: 200,
            start_page: step_id,
            declaration_markdown: "agree to the declaration",
            steps: [
              build(:question_step, :with_text_settings,
                    id: step_id,
                    position: 1,
                    is_optional: false),
            ])
    end

    before do
      ActiveResource::HttpMock.respond_to do |mock|
        mock.get "/api/v2/forms/200#{api_url_suffix}", req_headers, form_data.to_json, 200
      end

      get form_step_path(form_id: 200, form_slug: form_data.form_slug, step_slug: step_id, mode:)
    end

    it "adds the page ID to the instrumentation payload" do
      expect(log_lines.last["step_id"]).to eq(step_id.to_s)
    end

    it "adds the question_number to the instrumentation payload" do
      expect(log_lines.last["question_number"]).to eq(1)
    end

    it "adds the answer_type to the instrumentation payload" do
      expect(log_lines.last["answer_type"]).to eq("text")
    end
  end

  shared_examples "ordered steps" do
    it "redirects to first page when second request before first complete" do
      get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2)
      expect(response).to redirect_to(form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id))
    end

    it "redirects to first page when the page does not exist for the form" do
      get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 99_999_999)
      expect(response).to have_http_status(:found)
      expect(response.location).to eq(form_step_url(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id))
    end
  end

  shared_examples "page with footer" do
    it "Displays the privacy policy link on the page" do
      get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
      expect(response.body).to include("Privacy")
    end

    it "Displays the accessibility statement link on the page" do
      get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
      expect(response.body).to include("Accessibility statement")
    end

    it "Displays the Cookies link on the page" do
      get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
      expect(response.body).to include("Cookies")
    end
  end

  shared_examples "question page" do
    it "Returns a 200" do
      get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
      expect(response).to have_http_status(:ok)
    end

    context "when a page ID is an external ID" do
      let(:first_step_id) { "xc23ERo3" }

      it "returns a 200" do
        get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
        expect(response).to have_http_status(:ok)
      end
    end

    it "Returns the correct X-Robots-Tag header" do
      get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
      expect(response.headers["X-Robots-Tag"]).to eq("noindex, nofollow")
    end

    it "Displays the question text on the page" do
      get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
      expect(response.body).to include(form_data.steps.first.data.question_text)
    end

    context "with a page that has a previous page" do
      it "Displays a link to the previous page" do
        allow_any_instance_of(Flow::Context).to receive(:can_visit?).and_return(true)
        allow_any_instance_of(Flow::Context).to receive(:previous_step).and_return(OpenStruct.new(id: 1))
        get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2)
        expect(response.body).to include(form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id))
      end
    end

    context "with no questions answered" do
      it "redirects if a later page is requested" do
        get check_your_answers_path(2, form_data.form_slug, mode:)
        expect(response).to have_http_status(:found)
        expect(response.location).to eq(form_step_url(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id))
      end
    end
  end

  shared_examples "a translatable page" do
    let(:english_url) { form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, locale: "en") }
    let(:welsh_url) { form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, locale: "cy") }

    context "when the form is not multilingual" do
      let(:available_languages) { %w[en] }

      it "does not include the language switcher" do
        get english_url
        expect(response.body).not_to include(I18n.t("language_switcher.nav_label"))
      end
    end

    context "when the form is multilingual" do
      let(:available_languages) { %w[en cy] }

      it "includes the language switcher" do
        get english_url
        expect(response.body).to include(I18n.t("language_switcher.nav_label"))
        expect(response.body).to include("href=\"#{welsh_url}\"")
      end
    end
  end

  shared_examples "a change answer page" do
    it "Displays a back link to the check your answers page" do
      get form_change_answer_path(form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, mode:)
      expect(response.body).to include(check_your_answers_path(2, form_data.form_slug, mode:))
    end

    it "Passes the changing answers parameter in its submit request" do
      get form_change_answer_path(form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, mode:)
      expect(response.body).to include(save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, changing_existing_answer: true, answer_index: 1))
    end

    it_behaves_like "a translatable page" do
      let(:english_url) { form_change_answer_path(form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, mode:, locale: "en") }
      let(:welsh_url) { form_change_answer_path(form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, mode:, locale: "cy") }
    end
  end

  describe "submission logging" do
    let(:api_url_suffix) { "/live" }
    let(:mode) { "form" }
    let(:uuid) { "6f1c1c1e-3b0a-4a5e-9d55-0d3f6a1b2c3d" }

    before do
      allow(SecureRandom).to receive(:uuid).and_return(uuid)
    end

    it "logs the uuid generated when the first page is saved and on later requests" do
      post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "answer text" } }
      expect(log_lines.last["submission_uuid"]).to eq(uuid)

      get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2)
      expect(log_lines.last["submission_uuid"]).to eq(uuid)
    end

    it "does not log the uuid from a previous submission when redirecting to the first page" do
      post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "answer text" } }

      get form_path(mode:, form_id: 2, form_slug: form_data.form_slug)
      expect(response).to have_http_status(:redirect)
      expect(log_lines.last).not_to have_key("submission_uuid")
    end
  end

  describe "#show" do
    context "with preview mode on" do
      let(:api_url_suffix) { "/draft" }
      let(:mode) { "preview-draft" }

      it_behaves_like "ordered steps"

      it_behaves_like "page with footer"

      it_behaves_like "question page"

      it_behaves_like "a translatable page"
    end

    context "with preview mode off" do
      let(:api_url_suffix) { "/live" }
      let(:mode) { "form" }

      [
        "/form/2/1/check_your_answers_trailing",
        "/form/2/1/leading_check_your_answers",
        "/form/2/1/1/check_your_answers",
        "/form/2/1/1/ChEck_YouR_aNswers",
        "/form/2/1/1/%20123",
        "/form/2/1/__",
        "/form/2/1/debug.cgi",
        "/form/2/1/hsqldb%0A",
        "/form/2/1/index_sso.php",
        "/form/2/1/setup.php",
        "/form/2/1/test.cgi",
        "/form/2/1/x",
        "/form/2/1/toolongforanid0",
      ].each do |path|
        context "with an invalid URL: #{path}" do
          before do
            allow(Sentry).to receive(:capture_exception)
            get path
          end

          it "returns a 404" do
            expect(response).to have_http_status(:not_found)
          end

          it "does not send an exception to sentry" do
            expect(Sentry).not_to have_received(:capture_exception)
          end
        end
      end

      it_behaves_like "ordered steps"

      it_behaves_like "page with footer"

      it_behaves_like "question page"

      it_behaves_like "a translatable page"

      context "when there are no answers in the session" do
        it "clears submission details left over from a previous submission" do
          expect_any_instance_of(Flow::Context).to receive(:clear_submission_details).once
          get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
        end

        context "when there are already answers in the session" do
          before do
            allow_any_instance_of(Flow::Context).to receive(:starting_new_form?).and_return(false)
          end

          it "does not clear submission details" do
            expect_any_instance_of(Flow::Context).not_to receive(:clear_submission_details)
            get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
          end
        end
      end
    end

    context "when viewing a live form with no routing_conditions" do
      let(:mode) { "preview-live" }

      let(:first_step_in_form) do
        step_without_routing_conditions = attributes_for(:question_step, :with_text_settings,
                                                         id: 1,
                                                         next_step_id: 2,
                                                         is_optional: false).except(:routing_conditions)

        DataStruct.new(step_without_routing_conditions)
      end

      it "Returns a 200" do
        get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
        expect(response).to have_http_status(:ok)
      end
    end

    context "when page has routing conditions" do
      let(:first_step_in_form) do
        step_with_routing
      end

      let(:validation_errors) { [] }

      let(:second_step_in_form) do
        build :question_step, :with_text_settings,
              id: 2,
              next_step_id: 3,
              is_optional:
      end

      let(:third_step_in_form) do
        build :question_step, :with_text_settings,
              id: 3,
              is_optional:
      end

      let(:api_url_suffix) { "/draft" }
      let(:mode) { "preview-draft" }

      context "when the routing has a cannot_have_goto_page_before_routing_page error" do
        let(:validation_errors) { [{ name: "cannot_have_goto_page_before_routing_page" }] }

        it "returns a 422 response" do
          get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
          expect(response).to have_http_status(:unprocessable_content)
        end

        it "shows the error page" do
          get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
          link_url = "#{Settings.forms_admin.base_url}/forms/2/pages-by-external-id/1/routes"
          question_number = first_step_in_form.position
          expect(response.body).to include(I18n.t("errors.goto_page_routing_error.cannot_have_goto_page_before_routing_page.body_html", link_url:, question_number:))
        end

        it "logs an error event" do
          expect(EventLogger).to receive(:log_page_event).with("goto_page_before_routing_page_error", first_step_in_form.data.question_text, nil)
          get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
        end

        context "when the route is a secondary skip" do
          let(:page_with_secondary_skip) do
            build :selection_question_step,
                  id: 4,
                  next_step_id: nil,
                  skip_to_end: true,
                  routing_conditions: [build(:condition_resource, id: 2, routing_page_id: 4, check_page_id: 1, goto_page_id: 3, validation_errors:)],
                  is_optional: false
          end

          let(:steps_data) { [third_step_in_form, first_step_in_form, second_step_in_form, page_with_secondary_skip] }

          it "returns a 422 response" do
            get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 4)
            expect(response).to have_http_status(:unprocessable_content)
          end

          it "shows the error page" do
            get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 4)
            link_url = "#{Settings.forms_admin.base_url}/forms/2/pages-by-external-id/1/routes"
            question_number = first_step_in_form.position
            expect(response.body).to include(I18n.t("errors.goto_page_routing_error.cannot_have_goto_page_before_routing_page.body_html", link_url:, question_number:))
          end
        end
      end

      context "when the routing has a goto_page which does not exist" do
        let(:validation_errors) { [{ name: "goto_page_doesnt_exist" }] }

        it "returns a 422 response" do
          get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
          expect(response).to have_http_status(:unprocessable_content)
        end

        it "shows the error page" do
          get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
          link_url = "#{Settings.forms_admin.base_url}/forms/2/pages-by-external-id/1/routes"
          question_number = first_step_in_form.position
          expect(response.body).to include(I18n.t("errors.goto_page_routing_error.goto_page_doesnt_exist.body_html", link_url:, question_number:))
        end

        it "logs an error event" do
          expect(EventLogger).to receive(:log_page_event).with("goto_page_doesnt_exist_error", first_step_in_form.data.question_text, nil)
          get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
        end
      end
    end

    context "when page is repeatable" do
      let(:mode) { "form" }

      let(:first_step_in_form) { build :question_step, :with_repeatable, id: 1, next_step_id: second_step_in_form.id }

      it "shows the page as normal when there are no stored answers" do
        get form_step_path(mode:, form_id: form_data.form_id, form_slug: form_data.form_slug, step_slug: first_step_in_form.id, answer_index: 1)
        expect(response).to have_http_status(:ok)
      end

      it "returns 404 when given an invalid answer_index" do
        get form_step_path(mode:, form_id: form_data.form_id, form_slug: form_data.form_slug, step_slug: first_step_in_form.id, answer_index: 12)
        expect(response).to have_http_status(:not_found)
      end
    end

    context "when the page is a file upload question" do
      let(:first_step_in_form) do
        build :question_step,
              id: 1,
              next_step_id: 2,
              answer_type: "file",
              is_optional: true
      end

      before do
        allow(Flow::Context).to receive(:new).and_wrap_original do |original_method, *args|
          context_spy = original_method.call(form: args[0][:form], form_document: args[0][:form_document], store:)
          context_spy
        end
        get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
      end

      context "when the question has already been answered" do
        let(:store) do
          {
            answers: {
              form_data.form_id.to_s => {
                first_step_in_form.id.to_s => {
                  "original_filename" => "foo.png",
                  "uploaded_file_key" => "bar",
                },
              },
            },
          }
        end

        it "redirects to the review file route" do
          expect(response).to redirect_to review_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
        end
      end

      context "when the question hasn't been answered" do
        let(:store) { { answers: {} } }

        it "renders the show page template" do
          expect(response).to render_template("forms/step/show")
        end

        it "renders a form that POSTs to the /upload-file route" do
          expect(response.body).to include("action=\"#{upload_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)}\"")
        end
      end
    end

    it_behaves_like "a translatable page"
  end

  describe "#change" do
    context "with preview mode on" do
      let(:api_url_suffix) { "/draft" }
      let(:mode) { "preview-draft" }

      it_behaves_like "ordered steps"

      it_behaves_like "page with footer"

      it_behaves_like "question page"

      it_behaves_like "a change answer page"
    end

    context "with preview mode off" do
      let(:api_url_suffix) { "/live" }
      let(:mode) { "form" }

      [
        "/form/2/1/check_your_answers_trailing",
        "/form/2/1/leading_check_your_answers",
        "/form/2/1/1/check_your_answers",
        "/form/2/1/1/ChEck_YouR_aNswers",
        "/form/2/1/1/%20123",
        "/form/2/1/__",
        "/form/2/1/debug.cgi",
        "/form/2/1/hsqldb%0A",
        "/form/2/1/index_sso.php",
        "/form/2/1/setup.php",
        "/form/2/1/test.cgi",
        "/form/2/1/x",
        "/form/2/1/toolongforanid0",
      ].each do |path|
        context "with an invalid URL: #{path}" do
          before do
            allow(Sentry).to receive(:capture_exception)
            get path
          end

          it "returns a 404" do
            expect(response).to have_http_status(:not_found)
          end

          it "does not send an exception to sentry" do
            expect(Sentry).not_to have_received(:capture_exception)
          end
        end
      end

      it_behaves_like "ordered steps"

      it_behaves_like "page with footer"

      it_behaves_like "question page"

      it_behaves_like "a change answer page"
    end

    context "when viewing a live form with no routing_conditions" do
      let(:mode) { "preview-live" }

      let(:first_step_in_form) do
        step_without_routing_conditions = attributes_for(:question_step, :with_text_settings,
                                                         id: 1,
                                                         next_step_id: 2,
                                                         is_optional: false).except(:routing_conditions)

        DataStruct.new(step_without_routing_conditions)
      end

      it "Returns a 200" do
        get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
        expect(response).to have_http_status(:ok)
      end
    end

    context "when page has routing conditions" do
      let(:first_step_in_form) do
        step_with_routing
      end

      let(:validation_errors) { [] }

      let(:second_step_in_form) do
        build :question_step, :with_text_settings,
              id: 2,
              next_step_id: 3,
              is_optional:
      end

      let(:third_step_in_form) do
        build :question_step, :with_text_settings,
              id: 3,
              is_optional:
      end

      let(:api_url_suffix) { "/draft" }
      let(:mode) { "preview-draft" }

      context "when the routing has a cannot_have_goto_page_before_routing_page error" do
        let(:validation_errors) { [{ name: "cannot_have_goto_page_before_routing_page" }] }

        it "returns a 422 response" do
          get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
          expect(response).to have_http_status(:unprocessable_content)
        end

        it "shows the error page" do
          get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
          link_url = "#{Settings.forms_admin.base_url}/forms/2/pages-by-external-id/1/routes"
          question_number = first_step_in_form.position
          expect(response.body).to include(I18n.t("errors.goto_page_routing_error.cannot_have_goto_page_before_routing_page.body_html", link_url:, question_number:))
        end

        it "logs an error event" do
          expect(EventLogger).to receive(:log_page_event).with("goto_page_before_routing_page_error", first_step_in_form.data.question_text, nil)
          get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
        end

        context "when the route is a secondary skip" do
          let(:page_with_secondary_skip) do
            build :selection_question_step,
                  id: 4,
                  next_step_id: nil,
                  skip_to_end: true,
                  routing_conditions: [build(:condition_resource, id: 2, routing_page_id: 4, check_page_id: 1, goto_page_id: 3, validation_errors:)],
                  is_optional: false
          end

          let(:steps_data) { [third_step_in_form, first_step_in_form, second_step_in_form, page_with_secondary_skip] }

          it "returns a 422 response" do
            get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 4)
            expect(response).to have_http_status(:unprocessable_content)
          end

          it "shows the error page" do
            get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 4)
            link_url = "#{Settings.forms_admin.base_url}/forms/2/pages-by-external-id/1/routes"
            question_number = first_step_in_form.position
            expect(response.body).to include(I18n.t("errors.goto_page_routing_error.cannot_have_goto_page_before_routing_page.body_html", link_url:, question_number:))
          end
        end
      end

      context "when the routing has a goto_page which does not exist" do
        let(:validation_errors) { [{ name: "goto_page_doesnt_exist" }] }

        it "returns a 422 response" do
          get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
          expect(response).to have_http_status(:unprocessable_content)
        end

        it "shows the error page" do
          get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
          link_url = "#{Settings.forms_admin.base_url}/forms/2/pages-by-external-id/1/routes"
          question_number = first_step_in_form.position
          expect(response.body).to include(I18n.t("errors.goto_page_routing_error.goto_page_doesnt_exist.body_html", link_url:, question_number:))
        end

        it "logs an error event" do
          expect(EventLogger).to receive(:log_page_event).with("goto_page_doesnt_exist_error", first_step_in_form.data.question_text, nil)
          get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
        end
      end
    end

    context "when page is repeatable" do
      let(:mode) { "form" }

      let(:first_step_in_form) { build :question_step, :with_repeatable, id: 1, next_step_id: second_step_in_form.id }

      it "shows the page as normal when there are no stored answers" do
        get form_step_path(mode:, form_id: form_data.form_id, form_slug: form_data.form_slug, step_slug: first_step_in_form.id, answer_index: 1)
        expect(response).to have_http_status(:ok)
      end

      it "returns 404 when given an invalid answer_index" do
        get form_step_path(mode:, form_id: form_data.form_id, form_slug: form_data.form_slug, step_slug: first_step_in_form.id, answer_index: 12)
        expect(response).to have_http_status(:not_found)
      end
    end

    context "when the page is a file upload question" do
      let(:first_step_in_form) do
        build :question_step,
              id: 1,
              next_step_id: 2,
              answer_type: "file",
              is_optional: true
      end

      before do
        allow(Flow::Context).to receive(:new).and_wrap_original do |original_method, *args|
          context_spy = original_method.call(form: args[0][:form], form_document: args[0][:form_document], store:)
          context_spy
        end
        get form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
      end

      context "when the question has already been answered" do
        let(:store) do
          {
            answers: {
              form_data.form_id.to_s => {
                first_step_in_form.id.to_s => {
                  "original_filename" => "foo.png",
                  "uploaded_file_key" => "bar",
                },
              },
            },
          }
        end

        it "redirects to the review file route" do
          expect(response).to redirect_to review_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
        end
      end

      context "when the question hasn't been answered" do
        let(:store) { { answers: {} } }

        it "renders the show page template" do
          expect(response).to render_template("forms/step/show")
        end
      end
    end
  end

  describe "#save" do
    before do
      allow_any_instance_of(Flow::Context).to receive(:clear_submission_details)
    end

    shared_examples "for validating answer" do
      context "when the form is invalid" do
        before do
          allow_any_instance_of(Flow::Context).to receive(:can_visit?).and_return(true)
          allow_any_instance_of(Flow::Context).to receive(:previous_step).and_return(OpenStruct.new(id: 1))
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: second_step_in_form.id), params: { question: { text: "" }, changing_existing_answer: false }
        end

        it "renders the show page template" do
          expect(response).to render_template("forms/step/show")
        end

        it "returns 422" do
          expect(response).to have_http_status(:unprocessable_content)
        end

        it "adds validation_errors logging attribute" do
          expect(log_lines.last["validation_errors"]).to eq(["text: blank"])
        end

        it "assigns a back link to the previous page" do
          expect(assigns(:back_link)).to eq(form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id))
        end
      end
    end

    shared_examples "for redirecting after saving answer" do
      it "Redirects to the next page" do
        post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "answer text" }, changing_existing_answer: false }
        expect(response).to redirect_to(form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2))
      end

      it "does not add validation_errors logging attribute" do
        post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "answer text" }, changing_existing_answer: false }
        expect(log_lines.last.keys).not_to include("validation_errors")
      end

      context "when changing an existing answer" do
        it "Redirects to the check your answers page" do
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, params: { question: { text: "answer text" }, changing_existing_answer: true })
          expect(response).to redirect_to(check_your_answers_path(2, form_data.form_slug, mode:))
        end
      end

      context "with the final page" do
        context "when send_copy_of_answers is enabled on the form" do
          it "Redirects to the copy of answers page" do
            post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2), params: { question: { text: "answer text" } }
            expect(response).to redirect_to(copy_of_answers_path(2, form_data.form_slug, mode:))
          end
        end

        context "when send_copy_of_answers is disabled on the form" do
          let(:send_copy_of_answers) { "disabled" }

          it "Redirects to the check your answers page" do
            post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2), params: { question: { text: "answer text" } }
            expect(response).to redirect_to(check_your_answers_path(2, form_data.form_slug, mode:))
          end
        end
      end
    end

    context "with preview mode on" do
      let(:api_url_suffix) { "/draft" }
      let(:mode) { "preview-draft" }

      include_examples "for validating answer"
      include_examples "for redirecting after saving answer"

      context "when changing an existing answer" do
        it "does not log the change_answer_page_save event" do
          expect(EventLogger).not_to receive(:log)
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, params: { question: { text: "answer text" }, changing_existing_answer: true })
        end
      end

      context "with the first page" do
        it "does not log the first_page_save event" do
          expect(EventLogger).not_to receive(:log)
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "answer text" } }
        end

        it "starts a new submission in the session" do
          expect_any_instance_of(Flow::Context).to receive(:clear_submission_details).once
          expect_any_instance_of(Flow::Context).to receive(:generate_submission_uuid).once
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "answer text" } }
        end

        context "when there are already answers in the session" do
          before do
            allow_any_instance_of(Flow::Context).to receive(:starting_new_form?).and_return(false)
          end

          it "does not start a new submission" do
            expect_any_instance_of(Flow::Context).not_to receive(:clear_submission_details)
            expect_any_instance_of(Flow::Context).not_to receive(:generate_submission_uuid)
            post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "answer text" } }
          end
        end
      end

      context "with a subsequent page" do
        it "does not log the page_save event" do
          expect(EventLogger).not_to receive(:log)
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2), params: { question: { text: "answer text" } }
        end

        context "when there are no answers in the session" do
          it "starts a new submission" do
            expect_any_instance_of(Flow::Context).to receive(:clear_submission_details).once
            expect_any_instance_of(Flow::Context).to receive(:generate_submission_uuid).once
            post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2), params: { question: { text: "answer text" } }
          end
        end

        context "when there are already answers in the session" do
          before do
            allow_any_instance_of(Flow::Context).to receive(:starting_new_form?).and_return(false)
          end

          it "does not start a new submission" do
            expect_any_instance_of(Flow::Context).not_to receive(:clear_submission_details)
            expect_any_instance_of(Flow::Context).not_to receive(:generate_submission_uuid)
            post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2), params: { question: { text: "answer text" } }
          end
        end
      end
    end

    context "with preview mode off" do
      let(:api_url_suffix) { "/live" }
      let(:mode) { "form" }

      include_examples "for validating answer"
      include_examples "for redirecting after saving answer"

      context "when changing an existing answer" do
        it "Logs the change_answer_page_save event" do
          expect(EventLogger).to receive(:log_page_event).with("change_answer_page_save", first_step_in_form.data.question_text, nil)
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, params: { question: { text: "answer text" }, changing_existing_answer: true })
        end
      end

      context "with the first page" do
        it "Logs the first_page_save event" do
          expect(EventLogger).to receive(:log_page_event).with("first_page_save", first_step_in_form.data.question_text, nil)
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "answer text" } }
        end
      end

      context "with a subsequent page" do
        it "Logs the page_save event" do
          expect(EventLogger).to receive(:log_page_event).with("page_save", second_step_in_form.data.question_text, nil)
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2), params: { question: { text: "answer text" } }
        end
      end

      context "with an subsequent optional page" do
        let(:is_optional) { true }

        context "when an optional question is completed" do
          it "Logs the optional_save event with skipped_question as true" do
            expect(EventLogger).to receive(:log_page_event).with("optional_save", second_step_in_form.data.question_text, true)
            post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2), params: { question: { text: "" } }
          end
        end

        context "when an optional question is skipped" do
          it "Logs the optional_save event with skipped_question as false" do
            expect(EventLogger).to receive(:log_page_event).with("optional_save", second_step_in_form.data.question_text, false)
            post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2), params: { question: { text: "answer text" } }
          end
        end
      end
    end

    context "when page has routing conditions" do
      let(:first_step_in_form) do
        step_with_routing
      end

      let(:validation_errors) { [] }

      let(:second_step_in_form) do
        build :question_step, :with_text_settings,
              id: 2,
              next_step_id: 3,
              is_optional:
      end

      let(:third_step_in_form) do
        build :question_step, :with_text_settings,
              id: 3,
              is_optional:
      end

      let(:api_url_suffix) { "/draft" }
      let(:mode) { "preview-draft" }

      it "redirects to the goto page if answer value matches condition" do
        post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { selection: "Option 1" }, changing_existing_answer: false }
        expect(response).to redirect_to(form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 3))
      end

      context "when the answer_value does not match the condition" do
        it "redirects to the next page in the journey" do
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { selection: "Option 2" }, changing_existing_answer: false }
          expect(response).to redirect_to(form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2))
        end
      end

      context "when the routing has a cannot_have_goto_page_before_routing_page error" do
        let(:validation_errors) { [{ name: "cannot_have_goto_page_before_routing_page" }] }

        it "returns a 422 response" do
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { selection: "Option 2" }, changing_existing_answer: false }
          expect(response).to have_http_status(:unprocessable_content)
        end

        it "shows the error page" do
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { selection: "Option 2" }, changing_existing_answer: false }
          link_url = "#{Settings.forms_admin.base_url}/forms/2/pages-by-external-id/1/routes"
          question_number = first_step_in_form.position
          expect(response.body).to include(I18n.t("errors.goto_page_routing_error.cannot_have_goto_page_before_routing_page.body_html", link_url:, question_number:))
        end
      end

      # TODO: Add feature test to check how changing an existing routing answer value would work.
      # https://trello.com/c/ioopdSWO/3460-add-a-test-for-changing-an-existing-answer-with-routing
    end

    context "when page is repeatable" do
      let(:first_step_in_form) { build :question_step, :with_repeatable, id: 1, next_step_id: second_step_in_form.id }

      it "redirects to the add another answer page when given valid answer" do
        post save_form_step_path(mode:, form_id: form_data.form_id, form_slug: form_data.form_slug, step_slug: first_step_in_form.id, params: { question: { number: 12 } })
        expect(response).to redirect_to(add_another_answer_path(mode:, form_id: form_data.form_id, form_slug: form_data.form_slug, step_slug: first_step_in_form.id))
      end

      it "shows 404 if an invalid answer_index is given" do
        post save_form_step_path(mode:, form_id: form_data.form_id, form_slug: form_data.form_slug, step_slug: first_step_in_form.id, answer_index: 3, params: { question: { number: 12 } })
        expect(response).to have_http_status(:not_found)
      end

      context "and is optional" do
        let(:first_step_in_form) { build :question_step, :with_repeatable, is_optional: true, id: 1, next_step_id: second_step_in_form.id }

        it "redirects to the next page when not given an answer" do
          post save_form_step_path(mode:, form_id: form_data.form_id, form_slug: form_data.form_slug, step_slug: first_step_in_form.id, params: { question: { number: nil } })
          expect(response).to redirect_to(form_step_path(mode:, form_id: form_data.form_id, form_slug: form_data.form_slug, step_slug: second_step_in_form.id))
        end
      end
    end

    context "when the page is a file upload question" do
      let(:first_step_in_form) do
        build :question_step,
              id: 1,
              next_step_id: 2,
              answer_type: "file",
              is_optional: true
      end
      let(:question) { { file: "foo.txt" } }

      it "raises an error" do
        expect {
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: }
        }.to raise_error StandardError, "This action does not support file upload questions"
      end
    end

    context "when the page is a selection question with a none of the above question" do
      let(:first_step_in_form) do
        build(:selection_question_step,
              :with_none_of_the_above_question,
              id: 1,
              next_step_id: 2,
              selection_options:)
      end

      before do
        allow(EventLogger).to receive(:log_page_event)
        allow(CloudWatchService).to receive(:record_form_start_metric)
        post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, params:)
      end

      context "when there are less than 31 options and none of the above is selected" do
        let(:selection_options) { [{ name: "Option 1", value: "Option 1" }, { name: "Option 2", value: "Option 2" }] }
        let(:params) { { question: { selection: Question::Selection::NONE_OF_THE_ABOVE_VALUE, none_of_the_above_answer: "Another option" }, changing_existing_answer: false } }

        it "redirects to the next step in the form" do
          expect(response).to redirect_to form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2)
        end

        it "logs a page save event" do
          expect(EventLogger).to have_received(:log_page_event)
        end

        it "sends a started metric to CloudWatch" do
          expect(CloudWatchService).to have_received(:record_form_start_metric)
        end
      end

      context "when there are more than 30 options" do
        let(:selection_options) { 31.times.map { |i| { name: "Option #{i}", value: "Option #{i}" } } }

        context "when none of the above is selected" do
          let(:params) { { question: { selection: Question::Selection::NONE_OF_THE_ABOVE_VALUE }, changing_existing_answer: false } }

          it "redirects to the none of the above page" do
            expect(response).to redirect_to selection_none_of_the_above_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
          end

          context "when the save and exit button is used" do
            let(:save_and_return) { "enabled" }
            let(:params) { { question: { selection: Question::Selection::NONE_OF_THE_ABOVE_VALUE }, save_and_exit: "true" } }

            it "redirects to the save progress page" do
              expect(response).to redirect_to(save_progress_path(2, form_data.form_slug, mode:))
            end

            it "saves the answer" do
              expect(session[:answers]["2"]["1"]).to include("selection" => Question::Selection::NONE_OF_THE_ABOVE_VALUE)
            end
          end

          it "does not log a page save event" do
            expect(EventLogger).not_to have_received(:log_page_event)
          end

          it "does not send a started metric to CloudWatch" do
            expect(CloudWatchService).not_to have_received(:record_form_start_metric)
          end
        end

        context "when none of the above is not selected" do
          let(:params) { { question: { selection: selection_options[0][:name] }, changing_existing_answer: false } }

          it "redirects to the next step in the form" do
            expect(response).to redirect_to form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2)
          end
        end
      end
    end

    context "when the page is an exit question" do
      let(:exit_page) { build(:exit_page, heading: "Exit page heading", markdown: "Exit page markdown") }
      let(:first_step_in_form) do
        build(:selection_question_step,
              :with_exit_page,
              id: 1,
              next_step_id: 2,
              is_optional: false,
              exit_page:)
      end

      it "redirects to the exit page when exit page answer given" do
        post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, params: { question: { selection: "Option 1" }, changing_existing_answer: false })
        expect(response).to redirect_to exit_page_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, exit_page_id: exit_page.id)
      end

      context "when step has more than one exit page" do
        let(:exit_pages) { build_list(:exit_page, 2) }
        let(:first_step_in_form) do
          build(
            :selection_question_step,
            :with_exit_page,
            id: 1,
            next_step_id: 2,
            is_optional: false,
            selection_options: [
              { value: "Answer" },
              { value: "Go to exit page 1" },
              { value: "Go to exit page 2" },
            ],
            routing_conditions: [
              build(
                :condition_resource,
                :with_exit_page,
                routing_page_id: 1,
                answer_value: "Go to exit page 1",
                exit_page: exit_pages.first,
              ),
              build(
                :condition_resource,
                :with_exit_page,
                routing_page_id: 1,
                answer_value: "Go to exit page 2",
                exit_page: exit_pages.second,
              ),
            ],
            exit_pages:,
          )
        end

        it "redirects to the correct exit page" do
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, params: { question: { selection: "Go to exit page 2" }, changing_existing_answer: false })
          expect(response).to redirect_to exit_page_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, exit_page_id: exit_pages.second.id)
        end
      end

      context "when form document uses old-style exit pages" do
        let(:routing_condition) do
          build(
            :condition_resource,
            routing_page_id: 1,
            exit_page_heading: "Exit page heading",
            exit_page_markdown: "Exit page markdown",
          )
        end
        let(:first_step_in_form) do
          build(:selection_question_step,
                id: 1,
                next_step_id: 2,
                is_optional: false,
                routing_conditions: [routing_condition])
        end

        it "redirects to the exit page when exit page answer given" do
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, params: { question: { selection: "Option 1" }, changing_existing_answer: false })
          expect(response).to redirect_to exit_page_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
        end
      end

      it "redirects to the next step in the form when any other answer given" do
        post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, params: { question: { selection: "Option 2" }, changing_existing_answer: false })
        expect(response).to redirect_to form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2)
      end

      context "when the save and exit button is used" do
        let(:save_and_return) { "enabled" }

        it "redirects to the exit page when exit page answer given" do
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { selection: "Option 1" }, save_and_exit: "true" }
          expect(response).to redirect_to exit_page_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, exit_page_id: exit_page.id)
        end

        it "redirects to the save progress page when any other answer given" do
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { selection: "Option 2" }, save_and_exit: "true" }
          expect(response).to redirect_to(save_progress_path(2, form_data.form_slug, mode:))
        end
      end

      context "when none of the above routes to an exit page on a question with a follow-up question on a separate page" do
        let(:save_and_return) { "enabled" }
        let(:first_step_in_form) do
          build(:selection_question_step,
                :with_none_of_the_above_question,
                id: 1,
                next_step_id: 2,
                selection_options: 31.times.map { |i| { name: "Option #{i}", value: "Option #{i}" } },
                exit_pages: [exit_page],
                routing_conditions: [build(:condition_resource, :with_exit_page, exit_page:, routing_page_id: 1, check_page_id: 1, answer_value: Question::Selection::NONE_OF_THE_ABOVE_VALUE)])
        end

        let(:exit_page_url) { exit_page_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, exit_page_id: exit_page.id) }

        it "redirects to the exit page without asking the follow-up question" do
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { selection: Question::Selection::NONE_OF_THE_ABOVE_VALUE } }
          expect(response).to redirect_to(exit_page_url)
        end

        it "redirects to the exit page when changing an existing answer" do
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { selection: Question::Selection::NONE_OF_THE_ABOVE_VALUE }, changing_existing_answer: true }
          expect(response).to redirect_to(exit_page_url)
        end

        it "redirects to the exit page when the save and exit button is used" do
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { selection: Question::Selection::NONE_OF_THE_ABOVE_VALUE }, save_and_exit: "true" }
          expect(response).to redirect_to(exit_page_url)
        end
      end
    end

    context "when the save and exit button is used" do
      let(:save_and_return) { "enabled" }

      it "redirects to the save progress page" do
        post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "answer text" }, save_and_exit: "true" }
        expect(response).to redirect_to(save_progress_path(2, form_data.form_slug, mode:))
      end

      it "saves the answer" do
        post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "answer text" }, save_and_exit: "true" }
        expect(session[:answers]["2"]["1"]).to eq({ "text" => "answer text" })
      end

      it "logs the page save event" do
        expect(EventLogger).to receive(:log_page_event).with("first_page_save", first_step_in_form.data.question_text, nil)
        post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "answer text" }, save_and_exit: "true" }
      end

      it "has a back link on the save progress page to the question that was saved" do
        post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "answer 1" } }
        post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2), params: { question: { text: "answer 2" }, save_and_exit: "true" }
        follow_redirect!

        back_link_href = Capybara.string(response.body).find("a.govuk-back-link")[:href]
        expect(back_link_href).to eq form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2)
      end

      context "when the user is signed in to GOV.UK One Login" do
        before do
          allow_any_instance_of(AuthService).to receive(:logged_in?).and_return(true)
        end

        it "has a back link on the save progress page to the question that was saved" do
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "answer 1" } }
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2), params: { question: { text: "answer 2" }, save_and_exit: "true" }
          follow_redirect!

          back_link_href = Capybara.string(response.body).find("a.govuk-back-link")[:href]
          expect(back_link_href).to eq form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2)
        end
      end

      context "when save and exit is then used on the check your answers page" do
        let(:send_copy_of_answers) { "disabled" }

        it "has a back link on the save progress page to the check your answers page" do
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "answer 1" }, save_and_exit: "true" }
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2), params: { question: { text: "answer 2" } }
          get check_your_answers_path(mode:, form_id: 2, form_slug: form_data.form_slug)
          get save_progress_path(mode:, form_id: 2, form_slug: form_data.form_slug)

          back_link_href = Capybara.string(response.body).find("a.govuk-back-link")[:href]
          expect(back_link_href).to eq check_your_answers_path(mode:, form_id: 2, form_slug: form_data.form_slug)
        end
      end

      it "has a back link on the save progress page to the question when no answer is given" do
        post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "answer 1" }, save_and_exit: "true" }
        post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2), params: { question: { text: "" }, save_and_exit: "true" }
        follow_redirect!

        back_link_href = Capybara.string(response.body).find("a.govuk-back-link")[:href]
        expect(back_link_href).to eq form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2)
      end

      it "keeps changing_existing_answer in the back link when changing an answer" do
        post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "answer 1" } }
        post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2, changing_existing_answer: true), params: { question: { text: "answer 2" }, save_and_exit: "true" }
        follow_redirect!

        back_link_href = Capybara.string(response.body).find("a.govuk-back-link")[:href]
        expect(back_link_href).to eq form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2, changing_existing_answer: true)
      end

      context "when no answer is given" do
        before do
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "" }, save_and_exit: "true" }
        end

        it "redirects to the save progress page without validating the answer" do
          expect(response).to redirect_to(save_progress_path(2, form_data.form_slug, mode:))
        end

        it "does not save an answer" do
          expect(session[:answers]&.dig("2", "1")).to be_nil
        end
      end

      context "when no answer is given to an optional question that has not been answered before" do
        let(:first_step_in_form) do
          build :question_step, :with_text_settings, id: first_step_id, next_step_id: 2, is_optional: true
        end

        before do
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "" }, save_and_exit: "true" }
        end

        it "does not save an answer" do
          expect(session[:answers]&.dig("2", "1")).to be_nil
        end
      end

      context "when an existing answer is cleared" do
        let(:first_question_saved_answer) { { "text" => "old answer" } }
        let(:second_question_saved_answer) { { "text" => "second answer" } }

        let(:store) do
          {
            answers: {
              form_data.form_id.to_s => {
                first_step_id.to_s => first_question_saved_answer,
                second_step_in_form.id.to_s => second_question_saved_answer,
              },
            },
          }
        end

        before do
          allow(Flow::Context).to receive(:new).and_wrap_original do |original_method, *args|
            original_method.call(form: args[0][:form], form_document: args[0][:form_document], store:)
          end
        end

        context "when the question is optional" do
          let(:first_step_in_form) do
            build :question_step, :with_text_settings, id: first_step_id, next_step_id: 2, is_optional: true
          end

          before do
            post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "" }, save_and_exit: "true" }
          end

          it "redirects to the save progress page" do
            expect(response).to redirect_to(save_progress_path(2, form_data.form_slug, mode:))
          end

          it "saves a blank answer" do
            expect(store[:answers][form_data.form_id.to_s][first_step_id.to_s]).to eq({ "text" => "" })
          end

          it "does not change answers to other questions" do
            expect(store[:answers][form_data.form_id.to_s][second_step_in_form.id.to_s]).to eq(second_question_saved_answer)
          end
        end

        context "when the question is required" do
          let(:first_step_in_form) do
            build :question_step, :with_text_settings, id: first_step_id, next_step_id: 2, is_optional: false
          end

          before do
            post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "" }, save_and_exit: "true" }
          end

          it "redirects to the save progress page" do
            expect(response).to redirect_to(save_progress_path(2, form_data.form_slug, mode:))
          end

          it "removes the existing answer" do
            expect(store[:answers][form_data.form_id.to_s]).not_to have_key(first_step_id.to_s)
          end

          it "does not change answers to other questions" do
            expect(store[:answers][form_data.form_id.to_s][second_step_in_form.id.to_s]).to eq(second_question_saved_answer)
          end
        end

        context "when the question is repeatable" do
          let(:first_step_in_form) do
            build :question_step, :with_text_settings, :with_repeatable, id: first_step_id, next_step_id: 2, is_optional: false
          end

          let(:first_question_saved_answer) { [{ "text" => "first" }, { "text" => "second" }] }

          context "when one of the answers is cleared" do
            before do
              post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, answer_index: 1), params: { question: { text: "" }, save_and_exit: "true" }
            end

            it "removes only the cleared answer" do
              expect(store[:answers][form_data.form_id.to_s][first_step_id.to_s]).to eq([{ "text" => "second" }])
            end
          end

          context "when a new answer is left blank" do
            before do
              post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, answer_index: 3), params: { question: { text: "" }, save_and_exit: "true" }
            end

            it "keeps the existing answers" do
              expect(store[:answers][form_data.form_id.to_s][first_step_id.to_s]).to eq(first_question_saved_answer)
            end
          end

          context "when the only answer is cleared" do
            let(:first_question_saved_answer) { [{ "text" => "first" }] }

            before do
              post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, answer_index: 1), params: { question: { text: "" }, save_and_exit: "true" }
            end

            it "removes the stored answer" do
              expect(store[:answers][form_data.form_id.to_s]).not_to have_key(first_step_id.to_s)
            end
          end

          context "when the only answer to an optional question is cleared" do
            let(:first_step_in_form) do
              build :question_step, :with_text_settings, :with_repeatable, id: first_step_id, next_step_id: 2, is_optional: true
            end

            let(:first_question_saved_answer) { [{ "text" => "first" }] }

            before do
              post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, answer_index: 1), params: { question: { text: "" }, save_and_exit: "true" }
            end

            it "saves a blank answer" do
              expect(store[:answers][form_data.form_id.to_s][first_step_id.to_s]).to eq([{ "text" => "" }])
            end
          end
        end
      end

      context "when the answer is invalid" do
        let(:first_step_in_form) do
          build :question_step, id: first_step_id, next_step_id: 2, answer_type: "email", is_optional: false
        end

        before do
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { email: "not an email address" }, save_and_exit: "true" }
        end

        it "renders the show page template with errors" do
          expect(response).to render_template("forms/step/show")
          expect(response).to have_http_status(:unprocessable_content)
        end
      end

      context "when save and return is disabled on the form" do
        let(:save_and_return) { "disabled" }

        it "redirects to the next page" do
          post save_form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "answer text" }, save_and_exit: "true" }
          expect(response).to redirect_to(form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2))
        end
      end
    end
  end

  describe "GET upload-file" do
    let(:first_step_in_form) do
      build :question_step,
            id: 1,
            next_step_id: 2,
            answer_type: "file",
            is_optional: true
    end

    it "renders the question page" do
      get upload_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)

      expect(response).to have_http_status(:ok)
      expect(response).to render_template(:show)
      expect(response.body).to include("action=\"#{upload_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)}\"")
    end

    context "when switching language after a validation error on a multilingual form" do
      let(:available_languages) { %w[en cy] }
      let(:first_step_in_form) do
        build :question_step,
              id: 1,
              next_step_id: 2,
              answer_type: "file",
              is_optional: false
      end

      before do
        ActiveResource::HttpMock.respond_to do |mock|
          mock.get "/api/v2/forms/2#{api_url_suffix}", req_headers, form_data.to_json, 200
          mock.get "/api/v2/forms/2#{api_url_suffix}?language=cy", req_headers, form_data.to_json, 200
        end

        post upload_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { file: nil } }
      end

      it "links to the question page in Welsh without the submitted form data" do
        expect(response).to have_http_status(:unprocessable_content)

        welsh_link = Capybara.string(response.body).find_link("Cymraeg")[:href]
        expect(welsh_link).to eq upload_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, locale: "cy")

        get welsh_link

        expect(response).to have_http_status(:ok)
        expect(response).to render_template(:show)
        expect(response.body).to include(I18n.t("continue", locale: :cy))
      end
    end
  end

  describe "#save_file_upload" do
    before do
      allow_any_instance_of(Flow::Context).to receive(:clear_submission_details)
    end

    context "when the step is not a file upload question" do
      it "redirects to the step show page" do
        post upload_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: { text: "answer text" } }
        expect(response).to redirect_to form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
      end
    end

    context "when the step is a file upload question" do
      let(:first_step_in_form) do
        build :question_step,
              id: 1,
              next_step_id: 2,
              answer_type: "file",
              is_optional: true
      end

      context "when a file was uploaded" do
        let(:mock_s3_client) { Aws::S3::Client.new(stub_responses: true) }
        let(:tempfile) { Tempfile.new(%w[temp-file .jpeg]) }
        let(:content_type) { "image/jpeg" }
        let(:question) { { file: Rack::Test::UploadedFile.new(tempfile.path, content_type) } }

        before do
          File.write(tempfile, "some content")
          allow(Aws::S3::Client).to receive(:new).and_return(mock_s3_client)
          allow(mock_s3_client).to receive(:get_object_tagging).and_return({ tag_set: [{ key: "GuardDutyMalwareScanStatus", value: "NO_THREATS_FOUND" }] })
        end

        after do
          tempfile.unlink
        end

        it "redirects to the review file route" do
          post upload_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: }
          expect(response).to redirect_to review_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
        end

        it "displays a success banner" do
          post upload_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: }
          expect(flash[:success]).to eq(I18n.t("banner.success.file_uploaded"))
        end

        it "adds answer_metadata logging attribute" do
          post upload_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: }
          expect(log_lines.last["answer_metadata"]).to eq({
            "file_size_in_bytes" => tempfile.size,
            "file_type" => content_type,
          })
        end

        context "when changing an existing answer" do
          it "includes the changing_existing_answer query parameter in the redirect" do
            post upload_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, changing_existing_answer: true), params: { question: }
            expect(response).to redirect_to review_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id, changing_existing_answer: true)
          end
        end
      end

      context "when the question was skipped" do
        let(:question) { { file: nil } }

        it "redirects to the next step in the form" do
          post upload_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: }
          expect(response).to redirect_to form_step_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: 2)
        end
      end

      context "when the question has already been answered" do
        let(:question) { { file: nil } }
        let(:store) do
          {
            answers: {
              form_data.form_id.to_s => {
                first_step_in_form.id.to_s => {
                  "original_filename" => "foo.png",
                  "uploaded_file_key" => "bar",
                },
              },
            },
          }
        end

        before do
          allow(Flow::Context).to receive(:new).and_wrap_original do |original_method, *args|
            original_method.call(form: args[0][:form], form_document: args[0][:form_document], store:)
          end
        end

        it "redirects to the review file route" do
          post upload_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: }
          expect(response).to redirect_to review_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id)
        end

        it "does not change the stored answer" do
          post upload_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: }
          expect(store[:answers][form_data.form_id.to_s][first_step_in_form.id.to_s]).to eq(
            "original_filename" => "foo.png",
            "uploaded_file_key" => "bar",
          )
        end
      end

      context "when there were validation errors" do
        let(:tempfile) { Tempfile.new(%w[temp-file .gif]) }
        let(:content_type) { "image/gif" }
        let(:question) { { file: Rack::Test::UploadedFile.new(tempfile.path, content_type) } }

        before do
          post upload_file_path(mode:, form_id: 2, form_slug: form_data.form_slug, step_slug: first_step_id), params: { question: }
        end

        after do
          tempfile.unlink
        end

        it "renders the show page template" do
          expect(response).to render_template("forms/step/show")
        end

        it "returns 422" do
          expect(response).to have_http_status(:unprocessable_content)
        end

        it "adds validation_errors logging attribute" do
          expect(log_lines.last["validation_errors"]).to eq(["file: disallowed_type", "file: empty"])
        end

        it "adds answer_metadata logging attribute" do
          expect(log_lines.last["answer_metadata"]).to eq({
            "file_size_in_bytes" => tempfile.size,
            "file_type" => "image/gif",
          })
        end
      end
    end
  end
end
# rubocop:enable RSpec/AnyInstance
