class SubmissionBatchService
  def initialize(delivery:, form:, mode:)
    @delivery = delivery
    @submissions_query = delivery.submissions
    @form = form
    @mode = mode
  end

  def send_daily_batch(date:)
    files = build_csv_files do |csv_version|
      SubmissionFilenameGenerator.daily_batch_csv_filename(
        form_name: @form.name,
        mode:,
        csv_version:,
        date:,
      )
    end

    mail = SubmissionBatchMailer.daily_submission_batch_email(
      delivery:,
      form:,
      date:,
      mode:,
      files:,
    ).deliver_now

    CurrentJobLoggingAttributes.delivery_reference = mail.message_id
    mail.message_id
  end

  def send_weekly_batch(begin_date:, end_date:)
    files = build_csv_files do |csv_version|
      SubmissionFilenameGenerator.weekly_batch_csv_filename(
        form_name: @form.name,
        mode:,
        csv_version:,
        begin_date: begin_date,
        end_date: end_date,
      )
    end

    mail = SubmissionBatchMailer.weekly_submission_batch_email(
      delivery:,
      form:,
      begin_date:,
      end_date:,
      mode:,
      files:,
    ).deliver_now

    CurrentJobLoggingAttributes.delivery_reference = mail.message_id
    mail.message_id
  end

private

  attr_reader :delivery, :form, :mode

  def build_csv_files(&block)
    files = {}

    csvs = CsvGenerator.generate_batched_submissions(submissions_query: @submissions_query, is_s3_submission: false)
    csvs.each.with_index(1) do |csv, index|
      csv_version = csvs.size > 1 ? index : nil
      filename = block.call(csv_version)
      files[filename] = csv
    end

    files
  end
end
