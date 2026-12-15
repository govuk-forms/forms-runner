class WebhookSubmissionService
  # Raised when the webhook request fails in a way that might succeed if tried again, such as a timeout or 5xx response
  class RequestError < StandardError; end

  def initialize(submission:, delivery:)
    @submission = submission
    @webhook_url = delivery.webhook_url
  end

  def submit
    raise StandardError, "Webhook URL is not set" if @webhook_url.blank?

    # TODO: send the submission to the webhook URL as JSON, and raise RequestError if the request fails or doesn't
    # return a 2xx status
    raise StandardError, "Sending submissions to webhooks is not implemented yet"
  end
end
