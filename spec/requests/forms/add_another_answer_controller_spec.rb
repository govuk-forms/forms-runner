require "rails_helper"

RSpec.describe Forms::AddAnotherAnswerController, type: :request do
  let(:form) do
    build(:form_document, :with_support, form_id: 2, start_page: 1, steps:, available_languages:, save_and_return:)
  end

  let(:save_and_return) { "disabled" }

  let(:steps) { [previous_step_in_form, repeatable_step, next_step_in_form] }

  let(:previous_step_in_form) { build :question_step, :with_text_settings, id: 1, next_step_id: 2 }

  let(:repeatable_step) do
    build :question_step,
          :with_text_settings,
          id: 2,
          next_step_id: 3,
          is_optional: false,
          is_repeatable: true
  end

  let(:next_step_in_form) do
    build :question_step, :with_text_settings, id: 3
  end

  let(:req_headers) { { "Accept" => "application/json" } }

  let(:api_url_suffix) { "/draft" }

  let(:stored_answers) do
    [{ text: "answer 1" }, { text: "answer 2" }]
  end

  let(:store) do
    {
      answers: {
        form.form_id.to_s => {
          previous_step_in_form.id.to_s => { text: "previous answer" },
          repeatable_step.id.to_s => stored_answers,
        },
      },
    }
  end

  let(:available_languages) { %w[en] }

  before do
    ActiveResource::HttpMock.respond_to do |mock|
      mock.get "/api/v2/forms/#{form.form_id}#{api_url_suffix}", req_headers, form.to_json, 200
    end

    allow(Flow::Context).to receive(:new).and_wrap_original do |original_method, *args|
      context_spy = original_method.call(form: args[0][:form], form_document: args[0][:form_document], store:)
      context_spy
    end
  end

  describe "GET #show" do
    before do
      get add_another_answer_path(mode: "preview-draft", form_id: form.form_id, form_slug: form.form_slug, step_slug: repeatable_step.id)
    end

    it "renders the show template" do
      expect(response).to render_template(:show)
    end

    it "assigns @rows" do
      expect(assigns(:rows).count).to eq 2
    end

    it "assigns @back_link" do
      expect(assigns(:back_link)).to eq(form_step_path(mode: "preview-draft", form_id: form.form_id, form_slug: form.form_slug, step_slug: previous_step_in_form.id))
    end

    it "adds the change and remove links to each row" do
      expect(assigns(:rows).first[:actions].first[:text]).to eq("Change")
      expect(assigns(:rows).first[:actions].second[:text]).to eq("Remove")
      expect(response.body).to include(form_remove_answer_path(form.form_id, form.form_slug, repeatable_step.id, answer_index: 1, changing_existing_answer: nil))
    end

    it "initializes @add_another_answer_input" do
      expect(assigns(:add_another_answer_input)).to be_a(AddAnotherAnswerInput)
    end

    context "when the form is not multilingual" do
      it "does not include the language switcher" do
        expect(response.body).not_to include(I18n.t("language_switcher.nav_label"))
      end
    end

    context "when the form is multilingual" do
      let(:available_languages) { %w[en cy] }

      it "includes the language switcher" do
        expect(response.body).to include(I18n.t("language_switcher.nav_label"))
        expect(response.body).to include("href=\"#{add_another_answer_path(mode: 'preview-draft', form_id: form.form_id, form_slug: form.form_slug, step_slug: repeatable_step.id, locale: 'cy')}\"")
      end
    end
  end

  describe "GET #change" do
    before do
      get change_add_another_answer_path(mode: "preview-draft", form_id: form.form_id, form_slug: form.form_slug, step_slug: repeatable_step.id)
    end

    it "renders the show template" do
      expect(response).to render_template(:show)
    end

    it "assigns @rows" do
      expect(assigns(:rows).count).to eq 2
    end

    it "assigns @back_link" do
      expect(assigns(:back_link)).to eq(check_your_answers_path(mode: "preview-draft", form_id: form.form_id, form_slug: form.form_slug))
    end

    it "adds the change and remove links to each row" do
      expect(assigns(:rows).first[:actions].first[:text]).to eq("Change")
      expect(assigns(:rows).first[:actions].second[:text]).to eq("Remove")
      expect(response.body).to include(form_remove_answer_path(form.form_id, form.form_slug, repeatable_step.id, answer_index: 1, changing_existing_answer: nil))
    end

    it "initializes @add_another_answer_input" do
      expect(assigns(:add_another_answer_input)).to be_a(AddAnotherAnswerInput)
    end

    context "when the form is not multilingual" do
      it "does not include the language switcher" do
        expect(response.body).not_to include(I18n.t("language_switcher.nav_label"))
      end
    end

    context "when the form is multilingual" do
      let(:available_languages) { %w[en cy] }

      it "includes the language switcher" do
        expect(response.body).to include(I18n.t("language_switcher.nav_label"))
        expect(response.body).to include("href=\"#{change_add_another_answer_path(mode: 'preview-draft', form_id: form.form_id, form_slug: form.form_slug, step_slug: repeatable_step.id, locale: 'cy')}\"")
      end
    end
  end

  describe "POST #save" do
    before do
      post add_another_answer_path(mode: "preview-draft", form_id: form.form_id, form_slug: form.form_slug, step_slug: repeatable_step.id), params:
    end

    context "with valid params" do
      context "when adding another answer" do
        let(:params) { { add_another_answer_input: { add_another_answer: "yes" } } }

        it "redirects to first page to add another" do
          expect(response).to redirect_to(form_step_path(mode: "preview-draft", form_id: form.form_id, form_slug: form.form_slug, step_slug: repeatable_step.id, answer_index: 3))
        end
      end

      context "when not adding another answer" do
        let(:params) { { add_another_answer_input: { add_another_answer: "no" } } }

        it "redirects to next page" do
          expect(response).to redirect_to(form_step_path(mode: "preview-draft", form_id: form.form_id, form_slug: form.form_slug, step_slug: next_step_in_form.id))
        end
      end
    end

    context "with invalid params" do
      let(:params) { { add_another_answer_input: { add_another_answer: "" } } }

      it "renders the show template" do
        expect(response).to render_template(:show)
      end

      it "assigns @rows" do
        expect(assigns(:rows).count).to be_present
      end

      it "assigns @back_link" do
        expect(assigns(:back_link)).to eq(form_step_path(mode: "preview-draft", form_id: form.form_id, form_slug: form.form_slug, step_slug: previous_step_in_form.id))
      end
    end

    context "when the save and exit button is used" do
      let(:save_and_return) { "enabled" }
      let(:params) { { add_another_answer_input: { add_another_answer: "" }, save_and_exit: "true" } }

      it "redirects to the save progress page without validating the answer" do
        expect(response).to redirect_to(save_progress_path(mode: "preview-draft", form_id: form.form_id, form_slug: form.form_slug))
      end

      it "has a back link on the save progress page to the add another answer page" do
        post save_form_step_path(mode: "preview-draft", form_id: form.form_id, form_slug: form.form_slug, step_slug: previous_step_in_form.id), params: { question: { text: "previous answer" }, save_and_exit: "true" }
        post(add_another_answer_path(mode: "preview-draft", form_id: form.form_id, form_slug: form.form_slug, step_slug: repeatable_step.id), params:)
        follow_redirect!

        back_link_href = Capybara.string(response.body).find("a.govuk-back-link")[:href]
        expect(back_link_href).to eq add_another_answer_path(mode: "preview-draft", form_id: form.form_id, form_slug: form.form_slug, step_slug: repeatable_step.id)
      end
    end

    context "with the maximum number of answers" do
      let(:stored_answers) { Array.new(RepeatableStep::MAX_ANSWERS) { |i| { text: i.to_s } } }
      let(:params) { { add_another_answer_input: { add_another_answer: "yes" } } }

      it "renders the show template with an error" do
        post add_another_answer_path(mode: "preview-draft", form_id: form.form_id, form_slug: form.form_slug, step_slug: repeatable_step.id), params: { add_another_answer_input: { add_another_answer: "yes" } }
        expect(response).to render_template(:show)
        expect(response.body).to include("You cannot add another answer")
      end
    end
  end

  describe "redirect_if_not_repeating" do
    context "when step is not RepeatableStep" do
      it "redirects to form_step when not changing existing answer" do
        get add_another_answer_path(mode: "preview-draft", form_id: form.form_id, form_slug: form.form_slug, step_slug: next_step_in_form.id)
        expect(response).to redirect_to(form_step_path(mode: "preview-draft", form_id: form.form_id, form_slug: form.form_slug, step_slug: next_step_in_form.id))
      end

      it "redirects to form_change_answer_path when changing existing answer" do
        get change_add_another_answer_path(mode: "preview-draft", form_id: form.form_id, form_slug: form.form_slug, step_slug: next_step_in_form.id)
        expect(response).to redirect_to(form_change_answer_path(mode: "preview-draft", form_id: form.form_id, form_slug: form.form_slug, step_slug: next_step_in_form.id))
      end
    end
  end
end
