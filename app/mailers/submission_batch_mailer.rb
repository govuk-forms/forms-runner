class SubmissionBatchMailer < ApplicationMailer
  include DateTimeFormatHelper

  def daily_submission_batch_email(delivery:, form:, date:, mode:, files:)
    @delivery = delivery
    @submission_email = @delivery&.submission_email.presence || form.submission_email
    @form_name = form.name
    @date = format_date(date)
    @mode = mode
    @filenames = files.keys
    @subject = daily_batch_subject

    files.each do |name, file|
      attachments[name] = {
        encoding: "base64",
        content: Base64.encode64(file),
      }
    end

    mail(to: @submission_email, subject: @subject)
  end

  def weekly_submission_batch_email(delivery:, form:, begin_date:, end_date:, mode:, files:)
    @delivery = delivery
    @submission_email = @delivery&.submission_email.presence || form.submission_email
    @form_name = form.name
    @begin_date = format_date(begin_date)
    @end_date = format_date(end_date)
    @mode = mode
    @filenames = files.keys
    @subject = weekly_batch_subject

    files.each do |name, file|
      attachments[name] = {
        encoding: "base64",
        content: Base64.encode64(file),
      }
    end

    mail(to: @submission_email, subject: @subject)
  end

private

  def daily_batch_subject
    if @mode.preview?
      I18n.t("mailer.submission_batch.daily.subject_preview", form_name: @form_name, date: @date)
    else
      I18n.t("mailer.submission_batch.daily.subject", form_name: @form_name, date: @date)
    end
  end

  def weekly_batch_subject
    if @mode.preview?
      I18n.t("mailer.submission_batch.weekly.subject_preview", form_name: @form_name, begin_date: @begin_date, end_date: @end_date)
    else
      I18n.t("mailer.submission_batch.weekly.subject", form_name: @form_name, begin_date: @begin_date, end_date: @end_date)
    end
  end
end
