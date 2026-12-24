require "rails_helper"

RSpec.describe WebhookSubmissionService, :capture_logging do
  subject(:service) { described_class.new(submission:, delivery:) }

  let(:submission) { build :submission, form_document:, created_at: timestamp, reference: submission_reference }
  let(:delivery) do
    build :delivery, delivery_method: "webhook", formats:, webhook_url:, delivery_reference:,
                     webhook_endpoint_id: "webhook_7b7a3f5e2c1d4e8f9a6b0c3d2e1f4a5b", webhook_signing_secret_version: 2
  end
  let(:form_document) { build :form_document, form_id: 42 }
  let(:submission_reference) { Faker::Alphanumeric.alphanumeric(number: 8).upcase }
  let(:delivery_reference) { "msg_#{SecureRandom.uuid}" }
  let(:formats) { %w[json] }
  let(:webhook_url) { "https://example.com/webhook" }
  let(:timestamp) do
    Time.use_zone("London") { Time.zone.local(2022, 9, 14, 8, 24, 34) }
  end
  let(:journey) { instance_double(Flow::Journey, completed_steps: [step], all_steps: [step]) }
  let(:question) { build :text, question_text: "What is the meaning of life?", text: "42" }
  let(:step) { build :step, question: }
  let(:webhook_client) { instance_double(WebhookClient, post: instance_double(Net::HTTPOK, code: "200")) }
  let(:signing_secret) { "whsec_#{Base64.strict_encode64('k' * 32)}" }
  let(:signing_secret_service) { instance_double(WebhookSigningSecretService, signing_secret:) }

  before do
    allow(Flow::Journey).to receive(:new).and_return(journey)
    allow(WebhookClient).to receive(:new).and_return(webhook_client)
    allow(WebhookSigningSecretService).to receive(:new).and_return(signing_secret_service)
  end

  describe "#submit" do
    context "when the webhook request succeeds" do
      it "creates a client for the webhook URL with its signing secret" do
        service.submit

        expect(WebhookClient).to have_received(:new).with(url: webhook_url, signing_secret:)
      end

      it "generates the signing secret from the delivery's endpoint ID and signing secret version" do
        service.submit

        expect(WebhookSigningSecretService).to have_received(:new).with(endpoint_id: "webhook_7b7a3f5e2c1d4e8f9a6b0c3d2e1f4a5b", version: 2)
      end

      it "posts the payload with the delivery reference as the message ID" do
        service.submit

        expect(webhook_client).to have_received(:post).with(body: a_kind_of(String), message_id: delivery_reference)
      end

      it "posts a form.submitted event with the submission time and the JSON submission as its data" do
        service.submit

        expected_payload = {
          "type" => "form.submitted",
          "timestamp" => "2022-09-14T07:24:34.000Z",
          "data" => JSON.parse(JsonSubmissionGenerator.generate_submission(submission:, is_s3_submission: false)),
        }
        expect(webhook_client).to have_received(:post).with(
          body: satisfy { |body| JSON.parse(body) == expected_payload },
          message_id: delivery_reference,
        )
      end

      it "includes the answers in the submission data" do
        service.submit

        expect(webhook_client).to have_received(:post).with(
          body: satisfy { |body| JSON.parse(body)["data"]["answers"].pluck("question_text", "answer_text") == [["What is the meaning of life?", "42"]] },
          message_id: delivery_reference,
        )
      end
    end

    context "when the webhook responds with an error status" do
      before do
        allow(webhook_client).to receive(:post).and_raise(WebhookClient::RequestError.new("Webhook responded with status 503", response_status: 503))
      end

      it "raises the RequestError" do
        expect { service.submit }.to raise_error(WebhookClient::RequestError, "Webhook responded with status 503")
      end

      it "logs the response status" do
        expect { service.submit }.to raise_error(WebhookClient::RequestError)
        expect(log_lines).to include(hash_including(
                                       "level" => "WARN",
                                       "message" => "Failed to send submission to webhook",
                                       "webhook_response_status" => 503,
                                       "error_message" => "Webhook responded with status 503",
                                     ))
      end
    end

    context "when the webhook request fails without a response" do
      before do
        allow(webhook_client).to receive(:post).and_raise(WebhookClient::RequestError, "Webhook request failed: Net::OpenTimeout: execution expired")
      end

      it "logs the failure without a response status" do
        expect { service.submit }.to raise_error(WebhookClient::RequestError)
        expect(log_lines).to include(hash_including(
                                       "level" => "WARN",
                                       "message" => "Failed to send submission to webhook",
                                       "error_message" => "Webhook request failed: Net::OpenTimeout: execution expired",
                                     ))
        expect(log_lines.last).not_to have_key("webhook_response_status")
      end
    end

    context "when the delivery has no webhook URL" do
      let(:webhook_url) { nil }

      it "raises an error without sending a request" do
        expect { service.submit }.to raise_error(StandardError, "Webhook URL is not set")
        expect(webhook_client).not_to have_received(:post)
      end
    end

    context "when the delivery format is not JSON" do
      let(:formats) { %w[csv] }

      it "raises an error without sending a request" do
        expect { service.submit }.to raise_error(StandardError, 'Unsupported submission format: ["csv"]')
        expect(webhook_client).not_to have_received(:post)
      end
    end
  end
end
