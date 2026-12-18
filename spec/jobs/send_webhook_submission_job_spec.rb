require "rails_helper"

RSpec.describe SendWebhookSubmissionJob, type: :job do
  include ActiveJob::TestHelper

  let(:submission) do
    create(:submission).tap do |submission|
      submission.deliveries.create!(delivery_method: "webhook", formats: %w[json], webhook_url: "https://example.com/webhook", delivery_reference: "msg_#{SecureRandom.uuid}")
    end
  end
  let(:delivery) { submission.deliveries.first }
  let(:webhook_submission_service_spy) { instance_double(WebhookSubmissionService, submit: nil) }

  before do
    allow(WebhookSubmissionService).to receive(:new).and_return(webhook_submission_service_spy)
    allow(EventLogger).to receive(:log_form_event)
    allow(CloudWatchService).to receive(:record_submission_sent_metric)
    allow(CloudWatchService).to receive(:record_submission_delivery_latency_metric)
    allow(CloudWatchService).to receive(:record_job_failure_metric)
  end

  it "is enqueued on the submissions queue" do
    expect {
      described_class.perform_later(delivery)
    }.to have_enqueued_job(described_class).on_queue("submissions")
  end

  context "when the job is processed with a Delivery argument" do
    it "submits via the webhook" do
      perform_enqueued_jobs do
        described_class.perform_later(delivery)
      end

      expect(WebhookSubmissionService).to have_received(:new).with(submission:, delivery:)
      expect(webhook_submission_service_spy).to have_received(:submit)
    end

    it "logs submission send timing event and metric" do
      perform_enqueued_jobs do
        described_class.perform_later(delivery)
      end

      expect(EventLogger).to have_received(:log_form_event).with(
        "submission_sent",
        hash_including(milliseconds_since_scheduled: satisfy { |value| value.is_a?(Integer) && value >= 0 }),
      )
      expect(CloudWatchService).to have_received(:record_submission_sent_metric).with(
        satisfy { |value| value.is_a?(Integer) && value >= 0 },
      )
    end

    it "records the submission delivery latency metric" do
      freeze_time do
        submission.update!(created_at: 2.seconds.ago)

        perform_enqueued_jobs do
          described_class.perform_later(delivery)
        end
      end

      expect(CloudWatchService).to have_received(:record_submission_delivery_latency_metric).with(2000, "Webhook")
    end

    it "marks the delivery as delivered and updates the last attempt time" do
      freeze_time do
        perform_enqueued_jobs do
          described_class.perform_later(delivery)
        end

        expect(delivery.reload.last_attempt_at).to eq(Time.zone.now)
        expect(delivery.delivered_at).to eq(Time.zone.now)
        expect(delivery).to be_delivered
      end
    end
  end

  context "when recording a metric fails after the submission has been sent" do
    before do
      allow(CloudWatchService).to receive(:record_submission_delivery_latency_metric).and_raise(StandardError, "CloudWatch error")
    end

    it "leaves the delivery as delivered without sending it again" do
      described_class.perform_later(delivery)

      expect { perform_enqueued_jobs }.to raise_error(StandardError, "CloudWatch error")
      expect(described_class).not_to have_been_enqueued
      expect(webhook_submission_service_spy).to have_received(:submit).once
      expect(delivery.reload).to be_delivered
      expect(delivery.failed_at).to be_nil
    end
  end

  context "when there is an error during processing" do
    before do
      allow(webhook_submission_service_spy).to receive(:submit).and_raise(StandardError, "Test error")
    end

    it "raises an error" do
      expect { described_class.new.perform(delivery) }.to raise_error(StandardError, "Test error")
    end

    it "does not mark the delivery as delivered" do
      expect { described_class.new.perform(delivery) }.to raise_error(StandardError)
      expect(delivery.reload.delivered_at).to be_nil
      expect(delivery).to be_pending
    end

    it "sends cloudwatch metric for failure" do
      expect { described_class.new.perform(delivery) }.to raise_error(StandardError)
      expect(CloudWatchService).to have_received(:record_job_failure_metric).with("SendWebhookSubmissionJob")
    end

    it "does not record the submission delivery latency metric" do
      expect { described_class.new.perform(delivery) }.to raise_error(StandardError)
      expect(CloudWatchService).not_to have_received(:record_submission_delivery_latency_metric)
    end

    it "marks the delivery as failed without retrying" do
      described_class.perform_later(delivery)

      expect { perform_enqueued_jobs }.to raise_error(StandardError, "Test error")
      expect(described_class).not_to have_been_enqueued
      expect(delivery.reload).to be_failed
      expect(delivery.failure_reason).to eq("job_failed")
    end
  end

  context "when the webhook request fails with an error that can be retried" do
    before do
      allow(webhook_submission_service_spy).to receive(:submit).and_raise(WebhookClient::RequestError, "Request timed out")
    end

    it "leaves the delivery pending and enqueues a retry" do
      described_class.perform_later(delivery)
      perform_enqueued_jobs

      expect(described_class).to have_been_enqueued.with(delivery)
      expect(delivery.reload).to be_pending
    end

    it "marks the delivery as failed once the job has run out of retries" do
      perform_enqueued_jobs do
        described_class.perform_later(delivery)
      rescue WebhookClient::RequestError # If we don't catch the error, the test aborts prematurely
        nil
      end

      expect(webhook_submission_service_spy).to have_received(:submit).exactly(described_class::TOTAL_ATTEMPTS).times
      expect(delivery.reload).to be_failed
      expect(delivery.failure_reason).to eq("webhook_request_failed")
      expect(delivery.failure_details).to eq({ "exception_class" => "WebhookClient::RequestError", "message" => "Request timed out" })
    end
  end
end
