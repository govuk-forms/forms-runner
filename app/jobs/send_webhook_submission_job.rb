class SendWebhookSubmissionJob < SubmissionDeliveryJob
  # this translates to 24-28 hours of retrying
  TOTAL_ATTEMPTS = 14

  retry_on WebhookSubmissionService::RequestError, wait: :polynomially_longer, attempts: TOTAL_ATTEMPTS

  def perform(delivery)
    submission = delivery.submissions.sole
    set_submission_logging_attributes(submission:, delivery:)

    delivery.new_attempt!

    WebhookSubmissionService.new(submission:, delivery:).submit

    delivery.update!(delivered_at: Time.zone.now)
    record_submission_sent!
  rescue StandardError
    CloudWatchService.record_job_failure_metric(self.class.name)
    raise
  end
end
