require "rails_helper"

describe "forms/sign_out/confirm.html.erb" do
  let(:form) { build :form, save_and_return: "enabled" }
  let(:mode) { OpenStruct.new(preview_draft?: false, preview_archived?: false, preview_live?: false) }
  let(:sign_out_options_input) { SignOutOptionsInput.new }

  before do
    assign(:current_context, OpenStruct.new(form:))
    assign(:form, form)
    assign(:mode, mode)
    assign(:sign_out_options_input, sign_out_options_input)
    assign(:last_saved_at, Time.zone.local(2026, 5, 6, 12, 32))
    assign(:back_link, "/back")

    without_partial_double_verification do
      allow(view).to receive(:confirm_sign_out_path).with(form.id, form.form_slug).and_return("/sign-out/confirm")
    end

    render
  end

  it "has the correct page title" do
    expect(view.content_for(:title)).to eq "#{I18n.t('forms.sign_out.confirm.title')} - #{form.name}"
  end

  it "has the correct heading" do
    expect(rendered).to have_css("h1", text: I18n.t("forms.sign_out.confirm.title"))
  end

  it "has a back link" do
    expect(view.content_for(:back_link)).to have_link(I18n.t("forms.back"), href: "/back")
  end

  it "shows when the answers were last saved" do
    expect(rendered).to include(I18n.t("forms.sign_out.confirm.body_html", date: "6 May 2026", time: "12:32pm"))
  end

  it "asks whether the user wants to replace the saved version" do
    expect(rendered).to have_css("legend", text: I18n.t("forms.sign_out.confirm.legend"))
    expect(rendered).to have_field(I18n.t("forms.sign_out.confirm.overwrite"), type: :radio)
    expect(rendered).to have_field(I18n.t("forms.sign_out.confirm.continue_filling_in"), type: :radio)
    expect(rendered).to have_field(I18n.t("forms.sign_out.confirm.sign_out_without_saving"), type: :radio)
  end

  it "has a continue button that posts to confirm sign out" do
    expect(rendered).to have_css("form[action='/sign-out/confirm'][method='post']")
    expect(rendered).to have_button(I18n.t("continue"))
  end

  it "does not show an error summary" do
    expect(rendered).not_to have_css(".govuk-error-summary")
  end

  context "when the user has not chosen an option" do
    let(:sign_out_options_input) do
      SignOutOptionsInput.new.tap(&:validate)
    end

    it "has the page title with the error prefix" do
      expect(view.content_for(:title)).to eq "#{I18n.t('page_titles.error_prefix')}#{I18n.t('forms.sign_out.confirm.title')} - #{form.name}"
    end

    it "shows an error summary" do
      expect(rendered).to have_css(".govuk-error-summary", text: I18n.t("activemodel.errors.models.sign_out_options_input.attributes.sign_out_options.blank"))
    end

    it "shows the error message on the radios" do
      expect(rendered).to have_css(".govuk-error-message", text: I18n.t("activemodel.errors.models.sign_out_options_input.attributes.sign_out_options.blank"))
    end
  end
end
