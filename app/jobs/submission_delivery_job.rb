class SubmissionDeliveryJob < ApplicationJob
  queue_as :submissions

  # Jobs are enqueued before the transaction creating the delivery commits
  retry_on ActiveJob::DeserializationError, wait: :polynomially_longer, attempts: 5

  # Runs when the job raises an error it won't retry, or has run out of retries. Without this the delivery would stay
  # pending, even though nothing will try to send it again.
  after_discard do |_job, exception|
    mark_delivery_as_failed(exception)
  end

private

  def mark_delivery_as_failed(exception)
    # The job can fail after the submission has been sent, for example when recording metrics, and the delivery
    # mustn't be marked as failed then, or retrying failed deliveries would send it again
    return if @submission_sent

    # The delivery won't have been deserialized if the job failed because it doesn't exist
    delivery = arguments.first
    return unless delivery.is_a?(Delivery)

    delivery.update!(
      failed_at: Time.zone.now,
      failure_reason: failure_reason_for(exception),
      failure_details: { "exception_class" => exception.class.name, "message" => exception.message },
    )
  rescue StandardError => e
    # Don't raise, as ActiveJob would raise this error instead of the one that made the job fail
    Rails.logger.warn("Error marking delivery as failed - #{e.class.name}: #{e.message}")
    Sentry.capture_exception(e)
  end

  def failure_reason_for(exception)
    case exception
    when Aws::S3::Errors::NoSuchKey
      "uploaded_file_not_found"
    when WebhookClient::RequestError
      # The job only gives up on these once it has run out of retries
      "webhook_request_failed"
    else
      "job_failed"
    end
  end

  def record_submission_sent!
    @submission_sent = true

    milliseconds_since_scheduled = (Time.current - scheduled_at_or_enqueued_at).in_milliseconds.round
    EventLogger.log_form_event("submission_sent", { milliseconds_since_scheduled: })
    CloudWatchService.record_submission_sent_metric(milliseconds_since_scheduled)
  end

  def scheduled_at_or_enqueued_at
    scheduled_at || enqueued_at
  end
end
