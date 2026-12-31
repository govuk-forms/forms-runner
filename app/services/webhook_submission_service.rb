class WebhookSubmissionService
  def initialize(submission:, delivery:)
    @submission = submission
    @delivery = delivery
    @webhook_url = delivery.webhook_url
  end

  def submit
    raise StandardError, "Webhook URL is not set" if @webhook_url.blank?
    raise StandardError, "Unsupported submission format: #{@delivery.formats.inspect}" unless @delivery.formats == %w[json]

    response = WebhookClient.new(url: @webhook_url, signing_secret:).post(
      body: generate_payload,
      message_id: @delivery.delivery_reference,
    )

    Rails.logger.info("Sent submission to webhook", { webhook_response_status: response.code.to_i })
  rescue WebhookClient::RequestError => e
    Rails.logger.warn("Failed to send submission to webhook", {
      webhook_response_status: e.response_status,
      error_message: e.message,
    })
    raise
  end

private

  def signing_secret
    WebhookSigningSecretService.new(
      endpoint_id: @delivery.webhook_endpoint_id,
      version: @delivery.webhook_signing_secret_version,
    ).signing_secret
  end

  def generate_payload
    {
      type: "form.submitted",
      timestamp: @submission.submission_time.getutc.iso8601(3),
      # We don't send uploaded files to webhooks, only their filenames. is_s3_submission only changes the uploaded
      # filename, and we want the email version, which includes the submission reference.
      data: JsonSubmissionGenerator.submission_hash(submission: @submission, is_s3_submission: false),
    }.to_json
  end
end
