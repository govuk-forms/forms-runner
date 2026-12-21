class FormSubmissionService
  MAX_REGENERATE_REFERENCE_ATTEMPTS = 3

  include RedactionUtils

  class ConfirmationEmailToAddressError < StandardError; end

  class << self
    def call(**args)
      new(**args)
    end
  end

  def initialize(current_context:, email_confirmation_input:, mode:)
    @current_context = current_context
    @form = current_context.form
    @email_confirmation_input = email_confirmation_input
    @mode = mode
    @timestamp = submission_timestamp

    generate_submission_reference
  end

  def submit
    ensure_form_english

    validate_submission
    validate_confirmation_email_address if requested_confirmation?

    current_context.journey.completed_file_upload_questions.each(&:extend_life)

    submission = build_submission
    report_missing_submission_uuid if submission.submission_uuid.blank?

    regenerate_reference_attempts = 0
    begin
      Submission.transaction(requires_new: true) do
        submission.save!
        enqueue_deliveries(submission)
        delete_saved_progress
      end
    rescue ActiveRecord::RecordNotUnique => e
      existing_submission = find_identical_submission(submission)

      case e.cause.result.error_field(PG::Result::PG_DIAG_CONSTRAINT_NAME)
      when "index_submissions_on_submission_uuid"
        raise if existing_submission.nil?

        return ignore_duplicate_submission(existing_submission, submission)
      when "index_submissions_on_reference"
        return ignore_duplicate_submission(existing_submission, submission) if existing_submission

        raise if regenerate_reference_attempts >= MAX_REGENERATE_REFERENCE_ATTEMPTS

        regenerate_reference_attempts += 1
        duplicate_submission_reference = submission_reference
        generate_submission_reference
        submission.reference = submission_reference

        Rails.logger.info(
          "Re-generated reference because another submission with the same reference already exists",
          { duplicate_submission_reference: },
        )

        retry
      else
        raise
      end
    end

    Metrics.record_submission(form_id: form.id, form_name: form.name, mode:)

    LogEventService.log_submit(
      current_context,
      requested_email_confirmation: requested_confirmation?,
      preview: mode.preview?,
    )

    enqueue_send_confirmation_email_job(submission:) if requested_confirmation? || send_copy_of_answers?
  end

private

  attr_accessor :current_context, :form, :email_confirmation_input, :mode, :timestamp, :submission_reference, :localised_form

  def ensure_form_english
    return if form.english?

    fetch_english_language_form
  end

  def fetch_english_language_form
    english_form_document = Api::V2::FormDocumentRepository.find_with_mode(form_id: form.id, mode:)

    raise ActiveResource::ResourceNotFound.new(404, "Not Found") if english_form_document.nil?

    @welsh_form = form if form.welsh?
    @form = Form.new(english_form_document)
  end

  def welsh_form_document
    return unless current_context.submission_locale == :cy
    return @welsh_form.document_json if @welsh_form.present?

    Api::V2::FormDocumentRepository.find_with_mode(form_id: form.id, mode:, language: :cy)
  end

  def validate_submission
    raise StandardError, "Form id(#{form.id}) has no completed steps i.e questions/answers to submit" if current_context.completed_steps.blank?
  end

  def immediate_delivery_configurations
    delivery_configurations = Api::DeliveryConfigurationResource.from_form(form.id, draft: mode.preview_draft?).filter { |c| c.delivery_schedule == "immediate" }

    raise StandardError, "Form id(#{form.id}) has no immediate delivery configurations" if delivery_configurations.blank? && mode.live?

    delivery_configurations
  end

  def enqueue_deliveries(submission)
    immediate_delivery_configurations.each do |delivery_configuration|
      if skip_email_delivery_for_preview?(delivery_configuration)
        Rails.logger.info "Not creating an email delivery for preview submission, as the submission email address has not been set"
        next
      end

      enqueue_delivery(delivery_configuration, submission)
    end
  end

  def skip_email_delivery_for_preview?(delivery_configuration)
    delivery_configuration.delivery_method == "email" && mode.preview? && form.submission_email.blank?
  end

  def enqueue_delivery(delivery_configuration, submission)
    delivery = submission.deliveries.create!(
      delivery_schedule: :immediate,
      delivery_method: delivery_configuration.delivery_method,
      formats: delivery_configuration.formats,
      **delivery_method_attributes(delivery_configuration),
    )

    job_class = resolve_submission_job_class(delivery_configuration)
    enqueue_deliver_submission_job(job_class, submission, delivery)
  end

  def delivery_method_attributes(delivery_configuration)
    case delivery_configuration.delivery_method
    when "webhook"
      {
        webhook_url: delivery_configuration.webhook_url,
        delivery_reference: "msg_#{SecureRandom.uuid}",
      }
    else
      {}
    end
  end

  def resolve_submission_job_class(delivery_configuration)
    case delivery_configuration.delivery_method
    when "s3"
      SendS3SubmissionJob
    when "email"
      SendSubmissionJob
    when "webhook"
      SendWebhookSubmissionJob
    else
      raise "unrecognized delivery method #{delivery_configuration.delivery_method.inspect}"
    end
  end

  def build_submission
    Submission.new(
      reference: submission_reference,
      submission_uuid: current_context.get_submission_uuid,
      form_id: form.id,
      form_version: form.version,
      answers: current_context.answers,
      mode: mode,
      form_document: form.document_json,
      welsh_form_document: welsh_form_document,
      submission_locale: current_context.submission_locale,
      created_at: timestamp,
    )
  end

  def generate_submission_reference
    @submission_reference = current_context.generate_submission_reference

    CurrentRequestLoggingAttributes.submission_reference = submission_reference
  end

  # We still save the submission so the user isn't affected. Once we're confident this never happens we can require
  # a submission_uuid instead.
  def report_missing_submission_uuid
    message = "Attempted to save a submission without a submission_uuid"
    Sentry.capture_message(message, extra: { submission_reference: })
    Rails.logger.error(message)
  end

  def find_identical_submission(submission)
    existing_submission = Submission.find_by(submission_uuid: submission.submission_uuid)
    return if existing_submission.nil?

    identical = existing_submission.form_id == submission.form_id &&
      existing_submission.mode == submission.mode &&
      existing_submission.answers.as_json == submission.answers.as_json

    existing_submission if identical
  end

  def ignore_duplicate_submission(existing_submission, submission)
    if @submission_reference == existing_submission.reference
      duplicates = "reference, submission_uuid and answers"
    else
      @submission_reference = existing_submission.reference
      current_context.set_submission_reference(submission_reference)
      CurrentRequestLoggingAttributes.submission_reference = submission_reference

      duplicates = "submission_uuid and answers"
    end

    Rails.logger.info("Ignored duplicate submission request because a submission with the same #{duplicates} already exists",
                      { duplicate_submission_reference: submission.reference })
    nil
  end

  def enqueue_deliver_submission_job(job_class, submission, delivery)
    job_class.perform_later(delivery) do |job|
      next if job.successfully_enqueued?

      message_suffix = " Error: #{job.enqueue_error&.message}" if job.enqueue_error

      # If the first or only delivery job fails to enqueue, raise an error to roll back the transaction that saved the
      # submission, so the user sees an error and can retry
      if submission.deliveries.reload.one?
        raise StandardError, "Failed to enqueue delivery for method #{delivery.delivery_method} for submission with reference #{submission_reference}. The submission was deleted, so the user can retry.#{message_suffix}"
      else
        delivery.update!(
          failed_at: Time.zone.now,
          failure_reason: "enqueue_failed",
        )

        # Don't raise an exception so we will attempt to queue delivery remaining delivery methods
        message = "Failed to enqueue submission delivery. Some delivery methods were successfully enqueued, so this delivery needs to be re-attempted by running a rake task"
        log_extra_attributes = {
          delivery_id: delivery.id,
          delivery_method: delivery.delivery_method,
          enqueue_error: job.enqueue_error&.message,
        }
        Sentry.capture_message(message, extra: log_extra_attributes.merge({
          submission_reference: submission_reference,
        }))
        Rails.logger.error(message, log_extra_attributes)
      end
    end

    submission
  end

  def submission_timestamp
    time_zone = Rails.configuration.x.submission.time_zone || "UTC"
    Time.use_zone(time_zone) { Time.zone.now }
  end

  def validate_confirmation_email_address
    mail = Mail.new(to: email_confirmation_input.confirmation_email_address)
    to_address_error = mail.errors.select { |error| error[0] == "To" }.first
    return unless to_address_error

    redacted_error = redact_emails_from_sentry_message(to_address_error[2].to_s)
    Sentry.capture_message("ActionMailer error for To email address in confirmation email", extra: {
      action_mailer_error: redacted_error,
    })
    raise ConfirmationEmailToAddressError
  end

  def enqueue_send_confirmation_email_job(submission:)
    SendConfirmationEmailJob.perform_later(
      submission:,
      confirmation_email_address: confirmation_email_address,
      include_copy_of_answers: send_copy_of_answers?,
    ) do |job|
      next if job.successfully_enqueued?

      # The submission has already been created and its deliveries enqueued, so don't raise an exception and show the
      # user an error. Instead, report it so we know the confirmation email wasn't sent.
      message = "Failed to enqueue confirmation email"
      log_extra_attributes = { enqueue_error: job.enqueue_error&.message }
      Sentry.capture_message(message, extra: log_extra_attributes.merge({
        submission_reference: submission_reference,
      }))
      Rails.logger.error(message, log_extra_attributes)
    end
  end

  def requested_confirmation?
    email_confirmation_input.send_confirmation == "send_email"
  end

  def send_copy_of_answers?
    @current_context.will_send_copy_of_answers?
  end

  def confirmation_email_address
    if send_copy_of_answers?
      @current_context.get_copy_of_answers_email_address
    else
      email_confirmation_input.confirmation_email_address
    end
  end

  def delete_saved_progress
    IncompleteSubmission.find_by(submission_uuid: current_context.get_submission_uuid)&.destroy!
  end
end
