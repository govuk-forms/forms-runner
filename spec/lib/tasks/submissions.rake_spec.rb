require "rails_helper"

RSpec.describe "submissions.rake", type: :task do
  include ActiveJob::TestHelper

  describe "submissions:inspect_submission_data" do
    subject(:task) do
      Rake::Task["submissions:inspect_submission_data"]
    end

    let(:form_document) { build :form_document, :with_steps }
    let(:answers) { { form_document.steps.first.id => { selection: "Option 1" } } }

    before do
      create :submission, :sent, reference: "test_ref", form_document:, answers:
    end

    describe "given a submission reference" do
      it "displays an error message when submission is not found" do
        expect {
          task.invoke("non_existent_ref")
        }.to raise_error(SystemExit)
         .and output("Submission with reference non_existent_ref not found\n").to_stderr
      end

      it "displays submission data when found" do
        expect { task.invoke("test_ref") }.to output(a_string_including('reference: "test_ref"')).to_stdout
      end

      it "filters the answers" do
        expect { task.invoke("test_ref") }.not_to output(a_string_including("Option 1")).to_stdout
      end

      describe "given a step id" do
        it "displays the answers submitted by the user" do
          expect { task.invoke("test_ref", form_document.steps.first.id) }.to output(a_string_including("Option 1")).to_stdout
        end
      end
    end
  end

  describe "submissions:inspect_submission_deliveries" do
    subject(:task) do
      Rake::Task["submissions:inspect_submission_deliveries"]
    end

    let(:submission) { create :submission, reference: "test_ref" }

    it "displays an error message when submission is not found" do
      expect {
        task.invoke("non_existent_ref")
      }.to raise_error(SystemExit)
       .and output("Submission with reference non_existent_ref not found\n").to_stderr
    end

    it "displays the failure reason for a bounced delivery" do
      create :delivery, :bounced, submissions: [submission]

      expect { task.invoke("test_ref") }.to output(a_string_including("failure_reason: bounced")).to_stdout
    end

    it "displays the error for a failed delivery job" do
      delivery = create :delivery, submissions: [submission]
      job = create :solid_queue_job, arguments: { "arguments" => [{ "_aj_globalid" => delivery.to_global_id.to_s }] }
      create :solid_queue_failed_execution, job:, error: { "exception_class" => "StandardError", "message" => "Illegal address" }

      expect { task.invoke("test_ref") }.to output(a_string_including("error: StandardError: Illegal address")).to_stdout
    end

    context "when the delivery method is email" do
      let!(:delivery) { create :delivery, :email, submissions: [submission] }

      it "displays the submission email address" do
        expect { task.invoke("test_ref") }.to output(a_string_including("submission_email: #{delivery.submission_email}")).to_stdout
      end

      context "when the delivery has no delivery reference" do
        before do
          delivery.update!(delivery_reference: nil)
        end

        it "says the email hasn't been sent by SES" do
          expect { task.invoke("test_ref") }.to output(a_string_including("delivery_reference: (none, the email has not yet been sent by SES)")).to_stdout
        end
      end
    end

    context "when the delivery method is S3" do
      let!(:delivery) { create :delivery, :s3, submissions: [submission] }

      it "displays the submission S3 bucket details" do
        expect { task.invoke("test_ref") }
          .to output(a_string_including(<<-STDOUT)).to_stdout
  s3_bucket_aws_account_id: #{delivery.s3_bucket_aws_account_id}
  s3_bucket_name: #{delivery.s3_bucket_name}
  s3_bucket_region: #{delivery.s3_bucket_region}
          STDOUT
      end

      context "when the delivery has no delivery reference" do
        before do
          delivery.update!(delivery_reference: nil)
        end

        it "says the file hasn't been uploaded to S3" do
          expect { task.invoke("test_ref") }.to output(a_string_including("delivery_reference: (none, the file has not yet been uploaded to S3)")).to_stdout
        end
      end
    end

    context "when the delivery method is webhook" do
      let!(:delivery) { create :delivery, delivery_method: "webhook", webhook_url: "https://example.com/webhook", submissions: [submission] }

      it "displays the webhook URL" do
        expect { task.invoke("test_ref") }.to output(a_string_including("webhook_url: #{delivery.webhook_url}")).to_stdout
      end
    end
  end

  describe "submissions:list_undelivered_deliveries" do
    subject(:task) do
      Rake::Task["submissions:list_undelivered_deliveries"]
    end

    def create_delivery(*traits, mode: "form", submission_created_at: 1.hour.ago, **attributes)
      submission = create(:submission, mode:, created_at: submission_created_at)
      create(:delivery, *traits, submissions: [submission], **attributes)
    end

    it "only counts the deliveries counted by the metric" do
      create_delivery(:pending)
      create_delivery(:delivered)
      create_delivery(:pending, mode: "preview-live")
      create_delivery(:pending, delivery_method: "s3")
      create_delivery(:pending, :daily_scheduled_delivery)

      expect { task.invoke }.to output(a_string_including("1 undelivered immediate email deliveries for submissions with mode form\n")).to_stdout
    end

    context "when there are deliveries for submissions created in the last 30 minutes" do
      before do
        create_delivery(:pending, submission_created_at: 10.minutes.ago)
        create_delivery(:failed, submission_created_at: 10.minutes.ago)
        create_delivery(:pending, submission_created_at: 31.minutes.ago)
      end

      it "leaves out the recent pending deliveries" do
        expect { task.invoke }.to output(
          a_string_including("2 undelivered immediate email deliveries for submissions with mode form\n" \
                             "Not including 1 pending deliveries for submissions created in the last 30 minutes"),
        ).to_stdout
      end

      it "includes the recent pending deliveries when min_age_minutes is 0" do
        expect { task.invoke("form", "email", "10", "0") }.to output(
          a_string_including("3 undelivered immediate email deliveries for submissions with mode form\n\nBy reason:"),
        ).to_stdout
      end
    end

    it "reports pending webhook deliveries that haven't been attempted as not sent, even though they have a delivery reference" do
      create_delivery(:pending, delivery_method: "webhook", last_attempt_at: nil)

      expect { task.invoke("form", "webhook") }.to output(a_string_including("By reason:\n  not sent: 1\n")).to_stdout
    end

    it "reports pending webhook deliveries that have been attempted as retrying" do
      create_delivery(:pending, delivery_method: "webhook")

      expect { task.invoke("form", "webhook") }.to output(a_string_including("By reason:\n  retrying: 1\n")).to_stdout
    end

    it "aborts with a usage message when min_age_minutes is invalid" do
      expect { task.invoke("form", "email", "10", "-1") }.to raise_error(SystemExit)
        .and output("usage: rake submissions:list_undelivered_deliveries[<mode>,<delivery_method>,<limit>,<min_age_minutes>]\n").to_stderr
    end

    it "prints the failure details and failed delivery jobs for a delivery" do
      delivery = create_delivery(:failed, failure_reason: "smtp_error")
      job = create :solid_queue_job, arguments: { "arguments" => [{ "_aj_globalid" => delivery.to_global_id.to_s }] }
      create :solid_queue_failed_execution, job:, error: { "exception_class" => "StandardError", "message" => "Illegal address" }

      expect { task.invoke }.to output(
        a_string_including("failure_reason: smtp_error\n")
          .and(a_string_including("failed job: #{job.active_job_id}"))
          .and(a_string_including("error: StandardError: Illegal address")),
      ).to_stdout
    end
  end

  describe "submissions:check_delivery_statuses" do
    subject(:task) do
      Rake::Task["submissions:check_delivery_statuses"]
    end

    before do
      submissions = create_list :submission, 3
      create :delivery, submissions: [submissions[0]]
      create :delivery, :failed, submissions: [submissions[1]]
      create :delivery, :failed, submissions: [submissions[2]]
    end

    it "logs how many submissions there are for each mail status" do
      allow(Rails.logger).to receive(:info)
      expect(Rails.logger).to receive(:info).with("1 pending deliveries")
      expect(Rails.logger).to receive(:info).with("2 failed deliveries")

      task.invoke
    end
  end

  describe "submissions:list_failed_submissions_for_form" do
    subject(:task) do
      Rake::Task["submissions:list_failed_submissions_for_form"]
    end

    let(:form_id) { 42 }

    let!(:bounced_submission) { create :submission, :bounced, form_id: }
    let!(:another_bounced_submission) { create :submission, :bounced, form_id: }
    let!(:bounced_daily_delivery) { create :delivery, :failed, :daily_scheduled_delivery, submissions: [bounced_submission, another_bounced_submission] }
    let!(:bounced_weekly_delivery) { create :delivery, :failed, :weekly_scheduled_delivery, submissions: [bounced_submission, another_bounced_submission] }

    before do
      # create some submissions that won't be matched
      create(:submission, form_id:)
      create(:submission, :bounced, form_id: 99)
    end

    it "logs the bounced submissions" do
      expect(Rails.logger).to receive(:info).with("Found 4 failed submission deliveries for form with ID #{form_id}")
      expect(Rails.logger).to receive(:info).with "Immediate delivery - delivery method: email, submission reference: #{bounced_submission.reference}, created_at: #{bounced_submission.created_at}, last_attempt_at: #{bounced_submission.deliveries.first.last_attempt_at}"
      expect(Rails.logger).to receive(:info).with "Immediate delivery - delivery method: email, submission reference: #{another_bounced_submission.reference}, created_at: #{another_bounced_submission.created_at}, last_attempt_at: #{another_bounced_submission.deliveries.first.last_attempt_at}"
      expect(Rails.logger).to receive(:info).with "Daily batch delivery - delivery_reference: #{bounced_daily_delivery.delivery_reference}, created_at: #{bounced_daily_delivery.created_at}, last_attempt_at: #{bounced_daily_delivery.last_attempt_at}"
      expect(Rails.logger).to receive(:info).with "Weekly batch delivery - delivery_reference: #{bounced_weekly_delivery.delivery_reference}, created_at: #{bounced_weekly_delivery.created_at}, last_attempt_at: #{bounced_weekly_delivery.last_attempt_at}"
      task.invoke(form_id)
    end
  end

  describe "submissions:retry_failed_deliveries" do
    subject(:task) do
      Rake::Task["submissions:retry_failed_deliveries"]
    end

    let(:form_id) { 1 }
    let(:other_form_id) { 2 }
    let!(:bounced_submission) { create :submission, :bounced, form_id: }
    let!(:pending_submission) { create :submission, :sent, form_id: }
    let!(:bounced_daily_delivery) { create :delivery, :daily_scheduled_delivery, :failed, submissions: [bounced_submission] }
    let!(:bounced_weekly_delivery) { create :delivery, :weekly_scheduled_delivery, :failed, submissions: [bounced_submission] }

    before do
      create :submission, :sent, form_id: other_form_id
    end

    context "with valid arguments" do
      let(:valid_args) { [form_id] }

      it "logs how many deliveries to retry" do
        allow(Rails.logger).to receive(:info)
        expect(Rails.logger).to receive(:info).with("3 deliveries to retry for form with ID: #{form_id}")

        task.invoke(*valid_args)
      end

      context "with a form ID with bounced deliveries" do
        it "logs submissions that are being retried" do
          allow(Rails.logger).to receive(:info)
          bounced_immediate_delivery = bounced_submission.deliveries.immediate.sole
          expect(Rails.logger).to receive(:info).with("Retrying delivery with delivery_id: #{bounced_immediate_delivery.id} for submission with reference #{bounced_submission.reference} for form with ID: #{form_id}")
          expect(Rails.logger).to receive(:info).with("Retrying daily batch delivery with delivery_id: #{bounced_daily_delivery.id} for date: #{bounced_daily_delivery.batch_begin_at.to_date} for form with ID: #{form_id}")
          expect(Rails.logger).to receive(:info).with("Retrying weekly batch delivery with delivery_id: #{bounced_weekly_delivery.id} for week starting: #{bounced_weekly_delivery.batch_begin_at.to_date} for form with ID: #{form_id}")

          task.invoke(*valid_args)
        end

        it "enqueues bounced immediate deliveries for retrying" do
          bounced_immediate_delivery = bounced_submission.deliveries.immediate.sole

          expect {
            task.invoke(*valid_args)
          }.to have_enqueued_job(SendSubmissionJob).with(bounced_immediate_delivery)
        end

        context "when the failed immediate delivery is to S3" do
          let!(:failed_s3_delivery) { create :delivery, :failed, delivery_method: "s3", submissions: [bounced_submission] }

          it "enqueues an S3 submission job for retrying" do
            expect {
              task.invoke(*valid_args)
            }.to have_enqueued_job(SendS3SubmissionJob).with(failed_s3_delivery)
          end
        end

        it "enqueues bounced daily deliveries for retrying" do
          expect {
            task.invoke(*valid_args)
          }.to have_enqueued_job.with(delivery: bounced_daily_delivery)
        end

        it "does not enqueue pending submissions for retrying" do
          expect {
            task.invoke(*valid_args)
          }.not_to have_enqueued_job.with(pending_submission.deliveries.sole)
        end
      end

      context "with a form ID without bounced submissions" do
        let(:valid_args) { [other_form_id] }

        it "does not enqueue pending submissions for retrying" do
          expect {
            task.invoke(*valid_args)
          }.not_to have_enqueued_job
        end
      end
    end

    context "with invalid arguments" do
      let(:invalid_args) { [] }

      it "aborts with a usage message" do
        expect {
          task.invoke(*invalid_args)
        }.to raise_error(SystemExit)
               .and output("usage: rake submissions:retry_failed_deliveries[<form_id>]\n").to_stderr
      end
    end
  end

  describe "submissions:retry_delivery" do
    subject(:task) do
      Rake::Task["submissions:retry_delivery"]
    end

    let(:dry_run) { "false" }
    let(:submission) { create :submission, form_id: 1, reference: "submission-reference" }
    let!(:delivery) { create :delivery, :bounced, submissions: [submission] }

    before do
      create :delivery, :bounced, submissions: [submission]
    end

    context "when the delivery is an immediate email delivery" do
      it "only enqueues a job to send the submission email for the given delivery" do
        expect {
          task.invoke(delivery.id.to_s, dry_run)
        }.to have_enqueued_job.exactly(:once).and have_enqueued_job(SendSubmissionJob).with(delivery)
      end
    end

    context "when the delivery is an immediate S3 delivery" do
      let!(:delivery) { create :delivery, :failed, delivery_method: "s3", submissions: [submission] }

      it "only enqueues a job to upload the submission to S3 for the given delivery" do
        expect {
          task.invoke(delivery.id.to_s, dry_run)
        }.to have_enqueued_job.exactly(:once).and have_enqueued_job(SendS3SubmissionJob).with(delivery)
      end
    end

    context "when the delivery is an immediate webhook delivery" do
      let!(:delivery) { create :delivery, :failed, delivery_method: "webhook", submissions: [submission] }

      it "only enqueues a job to send the submission to the webhook for the given delivery" do
        expect {
          task.invoke(delivery.id.to_s, dry_run)
        }.to have_enqueued_job.exactly(:once).and have_enqueued_job(SendWebhookSubmissionJob).with(delivery)
      end
    end

    context "when the delivery is a batch delivery" do
      let!(:delivery) { create :delivery, :daily_scheduled_delivery, :failed, submissions: [submission] }

      it "aborts without enqueuing a job" do
        expect {
          expect {
            task.invoke(delivery.id.to_s, dry_run)
          }.to raise_error(SystemExit)
            .and output("Delivery with ID #{delivery.id} is a daily delivery, only immediate deliveries can be retried\n").to_stderr
        }.not_to have_enqueued_job
      end
    end

    context "when dry_run is true" do
      let(:dry_run) { "true" }

      it "does not enqueue a job" do
        expect {
          task.invoke(delivery.id.to_s, dry_run)
        }.not_to have_enqueued_job
      end

      it "logs the delivery that would be retried" do
        allow(Rails.logger).to receive(:info)
        expect(Rails.logger).to receive(:info).with("Would retry email delivery with delivery_id: #{delivery.id} and status: failed for submission with reference submission-reference for form with ID: 1")

        task.invoke(delivery.id.to_s, dry_run)
      end
    end

    context "when the delivery ID has a leading zero" do
      let!(:delivery) { create :delivery, :bounced, id: 1_000_000_000, submissions: [submission] }

      it "treats the ID as a decimal number" do
        expect {
          task.invoke("01000000000", dry_run)
        }.to have_enqueued_job(SendSubmissionJob).with(delivery)
      end
    end

    context "when given a delivery reference that starts with the ID of a delivery" do
      it "aborts with a usage message without enqueuing a job" do
        expect {
          expect {
            task.invoke("#{delivery.id}b01a1d3d5707c-9adbf550", dry_run)
          }.to raise_error(SystemExit)
            .and output("usage: rake submissions:retry_delivery[<delivery_id>,<dry_run>]\n").to_stderr
        }.not_to have_enqueued_job
      end
    end

    context "without a dry_run argument" do
      it "aborts with a usage message without enqueuing a job" do
        expect {
          expect {
            task.invoke(delivery.id.to_s)
          }.to raise_error(SystemExit)
            .and output("usage: rake submissions:retry_delivery[<delivery_id>,<dry_run>]\n").to_stderr
        }.not_to have_enqueued_job
      end
    end
  end

  describe "submissions:redo_delivery" do
    subject(:task) do
      Rake::Task["submissions:redo_delivery"]
    end

    let(:dry_run) { "false" }
    let(:delivery_id) { delivery.id.to_s }

    let(:email_delivery_configuration) { build(:delivery_configuration, :immediate_email, formats: %w[csv json]) }
    let(:s3_delivery_configuration) { build(:delivery_configuration, :immediate_s3, formats: %w[csv json], s3_bucket_region: "eu-west-1") }
    let(:webhook_delivery_configuration) { build(:delivery_configuration, delivery_method: "webhook", delivery_schedule: "immediate", formats: %w[json], webhook_url: "https://example.com/new-webhook", webhook_endpoint_id: "webhook_new", webhook_signing_secret_version: 2) }
    let(:draft_delivery_configuration) { build(:delivery_configuration, :immediate_email, formats: %w[json], submission_email: "newsubmissions@example.gov.uk") }
    let(:daily_email_delivery_configuration) { build(:delivery_configuration, :daily_email, formats: %w[csv json], submission_email: "newsubmissions@example.gov.uk") }
    let(:current_delivery_configurations) do
      [
        email_delivery_configuration,
        s3_delivery_configuration,
        webhook_delivery_configuration,
        daily_email_delivery_configuration,
      ]
    end
    let(:draft_delivery_configurations) do
      [
        draft_delivery_configuration,
      ]
    end

    let!(:delivery) { create :delivery, :email, :bounced, submissions: [submission] }
    let(:submission) { create :submission, form_id: 1, reference: "submission-reference", mode: mode }
    let(:mode) { "form" }

    before do
      req_headers = { "Accept" => "application/json" }
      ActiveResource::HttpMock.respond_to do |mock|
        mock.get "/api/v3/forms/1/delivery-configurations/current", req_headers, current_delivery_configurations.to_json
        mock.get "/api/v3/forms/1/delivery-configurations/draft", req_headers, draft_delivery_configurations.to_json
      end

      create :delivery, :bounced, submissions: [submission]
    end

    context "when the delivery is an immediate email delivery" do
      it "only enqueues a job to send the submission email for the given delivery" do
        expect {
          task.invoke(delivery_id, dry_run)
        }.to have_enqueued_job.exactly(:once)
         .and have_enqueued_job(SendSubmissionJob)
         .with(delivery)
      end

      it "uses the latest delivery configuration for the form" do
        expect {
          task.invoke(delivery_id, dry_run)
        }.to have_enqueued_job(SendSubmissionJob)
         .with(an_object_having_attributes(
                 formats: email_delivery_configuration.formats,
                 submission_email: email_delivery_configuration.submission_email,
               ))
      end

      it "updates the delivery record with the latest delivery configuration" do
        expect {
          task.invoke(delivery_id, dry_run)
          delivery.reload
        }.to change(delivery, :formats).to(email_delivery_configuration.formats)
         .and change(delivery, :submission_email).to(email_delivery_configuration.submission_email)
         .and not_change(delivery, :delivery_method).from("email")
      end
    end

    context "when the delivery is an immediate S3 delivery" do
      let!(:delivery) { create :delivery, :s3, :failed, submissions: [submission] }

      it "only enqueues a job to upload the submission to S3 for the given delivery" do
        expect {
          task.invoke(delivery.id.to_s, dry_run)
        }.to have_enqueued_job.exactly(:once)
         .and have_enqueued_job(SendS3SubmissionJob)
         .with(delivery)
      end

      it "uses the latest delivery configuration for the form" do
        expect {
          task.invoke(delivery_id, dry_run)
        }.to have_enqueued_job(SendS3SubmissionJob)
         .with(an_object_having_attributes(
                 formats: s3_delivery_configuration.formats,
                 s3_bucket_name: s3_delivery_configuration.s3_bucket_name,
                 s3_bucket_aws_account_id: s3_delivery_configuration.s3_bucket_aws_account_id,
                 s3_bucket_region: s3_delivery_configuration.s3_bucket_region,
               ))
      end

      it "updates the delivery record with the latest delivery configuration" do
        expect {
          task.invoke(delivery_id, dry_run)
          delivery.reload
        }.to change(delivery, :formats).to(email_delivery_configuration.formats)
         .and change(delivery, :s3_bucket_aws_account_id).to(s3_delivery_configuration.s3_bucket_aws_account_id)
         .and change(delivery, :s3_bucket_name).to(s3_delivery_configuration.s3_bucket_name)
         .and change(delivery, :s3_bucket_region).to(s3_delivery_configuration.s3_bucket_region)
         .and not_change(delivery, :delivery_method).from("s3")
      end
    end

    context "when the delivery is an immediate webhook delivery" do
      let!(:delivery) { create :delivery, :failed, delivery_method: "webhook", formats: %w[csv], webhook_url: "https://example.com/old-webhook", webhook_endpoint_id: "webhook_old", webhook_signing_secret_version: 1, submissions: [submission] }

      it "only enqueues a job to send the submission to the webhook for the given delivery" do
        expect {
          task.invoke(delivery_id, dry_run)
        }.to have_enqueued_job.exactly(:once)
         .and have_enqueued_job(SendWebhookSubmissionJob)
         .with(delivery)
      end

      it "updates the delivery record with the latest delivery configuration" do
        expect {
          task.invoke(delivery_id, dry_run)
          delivery.reload
        }.to change(delivery, :formats).to(webhook_delivery_configuration.formats)
         .and change(delivery, :webhook_url).to(webhook_delivery_configuration.webhook_url)
         .and change(delivery, :webhook_endpoint_id).to("webhook_new")
         .and change(delivery, :webhook_signing_secret_version).to(2)
         .and not_change(delivery, :delivery_method).from("webhook")
      end
    end

    context "when the delivery is for a draft submission" do
      let(:mode) { "preview-draft" }

      it "updates the delivery record with the latest delivery configuration for the draft form" do
        expect {
          task.invoke(delivery_id, dry_run)
          delivery.reload
        }.to change(delivery, :formats).to(draft_delivery_configuration.formats)
         .and change(delivery, :submission_email).to(draft_delivery_configuration.submission_email)
         .and not_change(delivery, :delivery_method)
      end
    end

    context "when the delivery is a batch delivery" do
      let!(:delivery) { create :delivery, :daily_scheduled_delivery, :failed, submissions: [submission] }

      it "only enqueues a job to send the batch email for the given delivery" do
        expect {
          task.invoke(delivery_id, dry_run)
        }.to have_enqueued_job.exactly(:once)
         .and have_enqueued_job(SendSubmissionBatchJob)
         .with(delivery:)
      end

      it "uses the latest delivery configuration for the form" do
        expect {
          task.invoke(delivery_id, dry_run)
        }.to have_enqueued_job(SendSubmissionBatchJob)
         .with(
           delivery: an_object_having_attributes(
             formats: daily_email_delivery_configuration.formats,
             submission_email: daily_email_delivery_configuration.submission_email,
           ),
         )
      end

      it "updates the delivery record with the latest delivery configuration" do
        expect {
          task.invoke(delivery_id, dry_run)
          delivery.reload
        }.to change(delivery, :submission_email).to(daily_email_delivery_configuration.submission_email)
         .and change(delivery, :formats).to(daily_email_delivery_configuration.formats)
         .and not_change(delivery, :delivery_method).from("email")
      end
    end

    context "when dry_run is true" do
      let(:dry_run) { "true" }

      it "does not enqueue a job" do
        expect {
          task.invoke(delivery_id, dry_run)
        }.not_to have_enqueued_job
      end

      it "logs the delivery that would be retried" do
        allow(Rails.logger).to receive(:info)
        expect(Rails.logger).to receive(:info).with <<~LOG
          Found delivery #{delivery.id}:
          Delivery #{delivery.id} immediate email failed
            Form 1
            Submission mode: form
            Submissions:
            - submission-reference
        LOG

        task.invoke(delivery_id, dry_run)
      end
    end

    context "when the delivery ID has a leading zero" do
      let!(:delivery) { create :delivery, :bounced, id: 1_000_000_000, submissions: [submission] }

      it "treats the ID as a decimal number" do
        expect {
          task.invoke("01000000000", dry_run)
        }.to have_enqueued_job(SendSubmissionJob)
         .with(delivery)
      end
    end

    context "when given a delivery reference that starts with the ID of a delivery" do
      it "aborts with a usage message without enqueuing a job" do
        expect {
          expect {
            task.invoke("#{delivery.id}b01a1d3d5707c-9adbf550", dry_run)
          }.to raise_error(SystemExit)
            .and output("usage: rake submissions:redo_delivery[<delivery_id>, <dry_run>]\n").to_stderr
        }.not_to have_enqueued_job
      end
    end

    context "without a dry_run argument" do
      it "aborts with a usage message without enqueuing a job" do
        expect {
          expect {
            task.invoke(delivery.id.to_s)
          }.to raise_error(SystemExit)
            .and output("usage: rake submissions:redo_delivery[<delivery_id>, <dry_run>]\n").to_stderr
        }.not_to have_enqueued_job
      end
    end
  end

  describe "submissions:delete_delivery" do
    subject(:task) do
      Rake::Task["submissions:delete_delivery"]
    end

    let(:dry_run) { "false" }
    let(:submission) { create :submission, form_id: 1, reference: "submission-reference" }
    let!(:delivery) { create :delivery, :failed, :not_sent, failure_reason: "uploaded_file_not_found", submissions: [submission] }

    before do
      allow(Rails.logger).to receive(:info)
      create :delivery, :delivered, delivery_method: "s3", submissions: [submission]
    end

    context "when the submission has another immediate delivery" do
      it "deletes the delivery" do
        task.invoke(delivery.id.to_s, dry_run)

        expect(Delivery.exists?(delivery.id)).to be false
      end

      it "logs the details of the deleted delivery" do
        task.invoke(delivery.id.to_s, dry_run)

        expect(Rails.logger).to have_received(:info).with(
          "Deleted email delivery with delivery_id: #{delivery.id}, status: failed, failure_reason: uploaded_file_not_found, " \
          "created_at: #{delivery.created_at} for submission with reference submission-reference for form with ID: 1",
        )
      end
    end

    context "when dry_run is true" do
      let(:dry_run) { "true" }

      it "does not delete the delivery" do
        task.invoke(delivery.id.to_s, dry_run)

        expect(Delivery.exists?(delivery.id)).to be true
      end
    end

    context "when the delivery is the submission's only immediate delivery" do
      before do
        submission.deliveries.where.not(id: delivery.id).destroy_all
        create :delivery, :daily_scheduled_delivery, submissions: [submission]
      end

      it "aborts without deleting the delivery" do
        expect {
          task.invoke(delivery.id.to_s, dry_run)
        }.to raise_error(SystemExit)
          .and output("Delivery with ID #{delivery.id} is the only immediate delivery for submission with reference submission-reference, delete the submission instead\n").to_stderr

        expect(Delivery.exists?(delivery.id)).to be true
      end
    end

    context "when the delivery has been delivered" do
      let!(:delivery) { create :delivery, :delivered, submissions: [submission] }

      it "aborts without deleting the delivery" do
        expect {
          task.invoke(delivery.id.to_s, dry_run)
        }.to raise_error(SystemExit)
          .and output("Delivery with ID #{delivery.id} has been delivered, only undelivered deliveries can be deleted\n").to_stderr

        expect(Delivery.exists?(delivery.id)).to be true
      end
    end

    context "when the delivery is a batch delivery" do
      let!(:delivery) { create :delivery, :daily_scheduled_delivery, :failed, submissions: [submission] }

      it "aborts without deleting the delivery" do
        expect {
          task.invoke(delivery.id.to_s, dry_run)
        }.to raise_error(SystemExit)
          .and output("Delivery with ID #{delivery.id} is a daily delivery, only immediate deliveries can be deleted\n").to_stderr

        expect(Delivery.exists?(delivery.id)).to be true
      end
    end

    context "when given a delivery reference that starts with the ID of a delivery" do
      it "aborts with a usage message without deleting the delivery" do
        expect {
          task.invoke("#{delivery.id}b01a1d3d5707c-9adbf550", dry_run)
        }.to raise_error(SystemExit)
          .and output("usage: rake submissions:delete_delivery[<delivery_id>,<dry_run>]\n").to_stderr

        expect(Delivery.exists?(delivery.id)).to be true
      end
    end
  end

  describe "submissions:disregard_bounced_delivery" do
    subject(:task) do
      Rake::Task["submissions:disregard_bounced_delivery"]
    end

    let(:delivery_reference) { "delivery-reference" }
    let(:args) { [delivery_reference] }
    let(:form_id) { 1 }
    let!(:submission) { create :submission, :bounced, form_id:, reference: "submission-reference" }
    let!(:delivery) { create :delivery, :failed, submissions: [submission], delivery_reference: delivery_reference }

    context "with valid arguments" do
      context "when the delivery is bounced" do
        it "logs delivery bounce has been disregarded" do
          allow(Rails.logger).to receive(:info)
          expect(Rails.logger).to receive(:info).with("Disregarded bounce of delivery with delivery_reference #{delivery_reference}")

          task.invoke(*args)
        end

        it "clears the bounced status" do
          task.invoke(*args)
          delivery.reload
          expect(delivery.failed_at).to be_nil
          expect(delivery.failure_reason).to be_nil
          expect(delivery.reload.pending?).to be true
        end
      end

      context "when the delivery has both delivered_at and failed_at set and is considered bounced" do
        let!(:delivery) { create :delivery, :failed_after_delivery, submissions: [submission], delivery_reference: delivery_reference }

        it "clears the bounced status" do
          task.invoke(*args)
          delivery.reload
          expect(delivery.failed_at).to be_nil
          expect(delivery.failure_reason).to be_nil
          expect(delivery.delivered_at).not_to be_nil
          expect(delivery.reload.delivered?).to be true
        end
      end

      context "when no delivery exists with that delivery_reference" do
        let(:args) { ["non-existent reference"] }

        it "logs that there is no delivery" do
          allow(Rails.logger).to receive(:info)
          expect(Rails.logger).to receive(:info).with("No delivery found with delivery_reference non-existent reference")

          task.invoke(*args)
        end
      end

      context "when the delivery has not bounced" do
        let!(:delivery) { create :delivery, submissions: [submission], delivery_reference: delivery_reference }

        it "logs that the delivery hasn't bounced" do
          allow(Rails.logger).to receive(:info)
          expect(Rails.logger).to receive(:info).with("Delivery with delivery_reference #{delivery_reference} hasn't bounced")

          task.invoke(*args)
        end

        it "does not update the delivery" do
          expect {
            task.invoke(*args)
          }.not_to(change { delivery.reload.attributes })
        end
      end
    end

    context "with invalid arguments" do
      let(:invalid_args) { [] }

      it "aborts with a usage message" do
        expect {
          task.invoke(*invalid_args)
        }.to raise_error(SystemExit)
               .and output("usage: rake submissions:disregard_bounced_delivery[<delivery_reference>]\n").to_stderr
      end
    end
  end

  describe "submissions:disregard_bounced_deliveries_for_form" do
    subject(:task) do
      Rake::Task["submissions:disregard_bounced_deliveries_for_form"]
    end

    let(:form_id) { 1 }
    let(:other_form_id) { 2 }
    let(:start_time) { "2024-01-01T00:00:00Z" }
    let(:end_time) { "2024-01-02T00:00:00Z" }
    let(:dry_run) { "false" }

    let!(:early_matching_delivery) do
      submission = create(:submission, form_id:)
      create :delivery, :failed, submissions: [submission], created_at: Time.parse("2024-01-01T12:00:00Z")
    end

    let!(:late_matching_delivery) do
      submission = create(:submission, form_id:)
      create :delivery, :failed, submissions: [submission], created_at: Time.parse("2024-01-01T18:00:00Z")
    end

    let!(:matching_batch_delivery) do
      submission = create(:submission, form_id:)
      create :delivery, :failed, :daily_scheduled_delivery, submissions: [submission], created_at: Time.parse("2024-01-01T12:00:00Z")
    end

    let!(:not_bounced_delivery) do
      submission = create(:submission, form_id:)
      create :delivery, submissions: [submission], created_at: Time.parse("2024-01-01T12:00:00Z")
    end

    let!(:non_matching_delivery_different_form) do
      submission = create(:submission, form_id: other_form_id)
      create :delivery, :failed, submissions: [submission], created_at: Time.parse("2024-01-01T12:00:00Z")
    end

    let!(:non_matching_delivery_different_time) do
      submission = create(:submission, form_id:)
      create :delivery, :failed, submissions: [submission], created_at: Time.parse("2023-12-31T23:59:59Z")
    end

    context "with valid arguments" do
      let(:valid_args) { [form_id, start_time, end_time, dry_run] }

      it "clears failed_at and failure_reason for matched deliveries" do
        expect {
          task.invoke(*valid_args)
        }.to change { early_matching_delivery.reload.failed_at }.to(nil)
               .and change { early_matching_delivery.reload.failure_reason }.to(nil)
               .and change { late_matching_delivery.reload.failed_at }.to(nil)
               .and change { late_matching_delivery.reload.failure_reason }.to(nil)
      end

      it "does not update non-matching deliveries or submissions" do
        expect {
          task.invoke(*valid_args)
        }.to not_change { not_bounced_delivery.reload.attributes }
               .and not_change { non_matching_delivery_different_form.reload.failed_at }
               .and(not_change { non_matching_delivery_different_time.reload.failed_at })
      end

      it "logs the deliveries to disregard" do
        allow(Rails.logger).to receive(:info)
        expect(Rails.logger).to receive(:info).with("Found 3 bounced submission deliveries to disregard for form ID #{form_id} in time range: #{Time.zone.parse(start_time)} to #{Time.zone.parse(end_time)}").once
        expect(Rails.logger).to receive(:info).with("Disregarded bounce of delivery with delivery_reference #{early_matching_delivery.delivery_reference}")
        expect(Rails.logger).to receive(:info).with("Disregarded bounce of delivery with delivery_reference #{late_matching_delivery.delivery_reference}")
        expect(Rails.logger).to receive(:info).with("Disregarded bounce of delivery with delivery_reference #{matching_batch_delivery.delivery_reference}")
        task.invoke(*valid_args)
      end

      context "when dry_run is true" do
        let(:dry_run) { "true" }

        it "does not update any deliveries" do
          expect {
            task.invoke(*valid_args)
          }.not_to(change { early_matching_delivery.reload.failed_at })
        end

        it "logs the deliveries that would be disregarded" do
          allow(Rails.logger).to receive(:info)
          expect(Rails.logger).to receive(:info).with("Would disregard bounce of delivery with delivery_reference #{early_matching_delivery.delivery_reference} which was created at #{early_matching_delivery.created_at}")
          expect(Rails.logger).to receive(:info).with("Would disregard bounce of delivery with delivery_reference #{late_matching_delivery.delivery_reference} which was created at #{late_matching_delivery.created_at}")
          expect(Rails.logger).to receive(:info).with("Would disregard bounce of delivery with delivery_reference #{matching_batch_delivery.delivery_reference} which was created at #{matching_batch_delivery.created_at}")
          task.invoke(*valid_args)
        end
      end
    end

    context "with invalid arguments" do
      it "aborts when form_id is missing" do
        expect {
          task.invoke("", start_time, end_time, dry_run)
        }.to raise_error(SystemExit)
               .and output("usage: rake submissions:disregard_bounced_deliveries_for_form[<form_id>, <start_timestamp>, <end_timestamp>, <dry_run>]\n").to_stderr
      end

      it "aborts when start_timestamp is missing" do
        expect {
          task.invoke(form_id, "", end_time, dry_run)
        }.to raise_error(SystemExit)
               .and output("usage: rake submissions:disregard_bounced_deliveries_for_form[<form_id>, <start_timestamp>, <end_timestamp>, <dry_run>]\n").to_stderr
      end

      it "aborts when end_timestamp is missing" do
        expect {
          task.invoke(form_id, start_time, "", dry_run)
        }.to raise_error(SystemExit)
               .and output("usage: rake submissions:disregard_bounced_deliveries_for_form[<form_id>, <start_timestamp>, <end_timestamp>, <dry_run>]\n").to_stderr
      end

      it "aborts when start_timestamp is invalid" do
        expect {
          task.invoke(form_id, "invalid-date", end_time, dry_run)
        }.to raise_error(SystemExit)
               .and output("Error: Invalid timestamp format. Use ISO 8601 format (e.g. '2024-01-01T00:00:00Z')\n").to_stderr
      end

      it "aborts when end_timestamp is invalid" do
        expect {
          task.invoke(form_id, start_time, "invalid-date", dry_run)
        }.to raise_error(SystemExit)
               .and output("Error: Invalid timestamp format. Use ISO 8601 format (e.g. '2024-01-01T00:00:00Z')\n").to_stderr
      end

      it "aborts when start_timestamp is after end_timestamp" do
        expect {
          task.invoke(form_id, "2024-01-02T00:00:00Z", "2024-01-01T00:00:00Z", dry_run)
        }.to raise_error(SystemExit)
               .and output("Error: Start timestamp must be before end timestamp\n").to_stderr
      end

      it "aborts when start_timestamp equals end_timestamp" do
        expect {
          task.invoke(form_id, start_time, start_time, dry_run)
        }.to raise_error(SystemExit)
               .and output("Error: Start timestamp must be before end timestamp\n").to_stderr
      end

      it "aborts when dry_run is an invalid value" do
        expect {
          task.invoke(form_id, start_time, start_time, "foo")
        }.to raise_error(SystemExit)
               .and output("usage: rake submissions:disregard_bounced_deliveries_for_form[<form_id>, <start_timestamp>, <end_timestamp>, <dry_run>]\n").to_stderr
      end
    end
  end

  describe "submissions:redeliver_submissions_by_date" do
    subject(:task) do
      Rake::Task["submissions:redeliver_submissions_by_date"]
    end

    let(:form_id) { 1 }
    let(:other_form_id) { 2 }
    let(:start_time) { "2024-01-01T00:00:00Z" }
    let(:end_time) { "2024-01-02T00:00:00Z" }
    let(:dry_run) { "false" }

    let!(:early_matching_submission) do
      create :submission,
             :sent,
             form_id:,
             created_at: Time.parse("2024-01-01T12:00:00Z"),
             reference: "ref1"
    end

    let!(:late_matching_submission) do
      create :submission,
             :sent,
             form_id:,
             created_at: Time.parse("2024-01-01T18:00:00Z"),
             reference: "ref2"
    end

    let!(:non_matching_submission_different_form) do
      create :submission,
             :sent,
             form_id: other_form_id,
             created_at: Time.parse("2024-01-01T12:00:00Z"),
             reference: "ref3"
    end

    let!(:non_matching_submission_different_time) do
      create :submission,
             :sent,
             form_id:,
             created_at: Time.parse("2023-12-31T23:59:59Z"),
             reference: "ref4"
    end

    context "with valid arguments" do
      let(:valid_args) { [form_id, start_time, end_time, dry_run] }

      it "enqueues the immediate deliveries of matching submissions for re-delivery" do
        expect {
          task.invoke(*valid_args)
        }.to have_enqueued_job(SendSubmissionJob).with(early_matching_submission.deliveries.sole)
                                                 .and have_enqueued_job(SendSubmissionJob).with(late_matching_submission.deliveries.sole)
      end

      it "does not enqueue non-matching submissions" do
        expect {
          task.invoke(*valid_args)
        }.not_to have_enqueued_job(SendSubmissionJob).with(non_matching_submission_different_form.deliveries.sole)

        expect {
          task.invoke(*valid_args)
        }.not_to have_enqueued_job(SendSubmissionJob).with(non_matching_submission_different_time.deliveries.sole)
      end

      context "when a matching submission has an S3 delivery" do
        let!(:s3_delivery) { create :delivery, delivery_method: "s3", submissions: [early_matching_submission] }

        it "does not enqueue a job for the S3 delivery" do
          expect {
            task.invoke(*valid_args)
          }.not_to have_enqueued_job.with(s3_delivery)
        end

        it "still enqueues a job for the email delivery" do
          email_delivery = early_matching_submission.deliveries.email.sole

          expect {
            task.invoke(*valid_args)
          }.to have_enqueued_job(SendSubmissionJob).with(email_delivery)
        end
      end

      context "when dry_run is true" do
        let(:dry_run) { "true" }

        it "does not enqueue any jobs" do
          expect {
            task.invoke(*valid_args)
          }.not_to have_enqueued_job(SendSubmissionJob)
        end
      end

      context "when no submissions match the criteria" do
        let(:valid_args) { [form_id, "2025-01-01T00:00:00Z", "2025-01-02T00:00:00Z", dry_run] }

        it "does not enqueue any jobs" do
          expect {
            task.invoke(*valid_args)
          }.not_to have_enqueued_job(SendSubmissionJob)
        end
      end
    end

    context "with invalid arguments" do
      it "aborts when form_id is missing" do
        expect {
          task.invoke("", start_time, end_time, dry_run)
        }.to raise_error(SystemExit)
               .and output("usage: rake submissions:redeliver_submissions_by_date[<form_id>,<start_timestamp>,<end_timestamp>,<dry_run>]\n").to_stderr
      end

      it "aborts when start_timestamp is missing" do
        expect {
          task.invoke(form_id, "", end_time, dry_run)
        }.to raise_error(SystemExit)
               .and output("usage: rake submissions:redeliver_submissions_by_date[<form_id>,<start_timestamp>,<end_timestamp>,<dry_run>]\n").to_stderr
      end

      it "aborts when end_timestamp is missing" do
        expect {
          task.invoke(form_id, start_time, "", dry_run)
        }.to raise_error(SystemExit)
               .and output("usage: rake submissions:redeliver_submissions_by_date[<form_id>,<start_timestamp>,<end_timestamp>,<dry_run>]\n").to_stderr
      end

      it "aborts when start_timestamp is invalid" do
        expect {
          task.invoke(form_id, "invalid-date", end_time, dry_run)
        }.to raise_error(SystemExit)
               .and output("Error: Invalid timestamp format. Use ISO 8601 format (e.g. '2024-01-01T00:00:00Z')\n").to_stderr
      end

      it "aborts when end_timestamp is invalid" do
        expect {
          task.invoke(form_id, start_time, "invalid-date", dry_run)
        }.to raise_error(SystemExit)
               .and output("Error: Invalid timestamp format. Use ISO 8601 format (e.g. '2024-01-01T00:00:00Z')\n").to_stderr
      end

      it "aborts when start_timestamp is after end_timestamp" do
        expect {
          task.invoke(form_id, "2024-01-02T00:00:00Z", "2024-01-01T00:00:00Z", dry_run)
        }.to raise_error(SystemExit)
               .and output("Error: Start timestamp must be before end timestamp\n").to_stderr
      end

      it "aborts when start_timestamp equals end_timestamp" do
        expect {
          task.invoke(form_id, start_time, start_time, dry_run)
        }.to raise_error(SystemExit)
               .and output("Error: Start timestamp must be before end timestamp\n").to_stderr
      end

      it "aborts when dry_run is an invalid value" do
        expect {
          task.invoke(form_id, start_time, start_time, "foo")
        }.to raise_error(SystemExit)
               .and output("usage: rake submissions:redeliver_submissions_by_date[<form_id>,<start_timestamp>,<end_timestamp>,<dry_run>]\n").to_stderr
      end
    end
  end

  describe "submissions:redeliver_batches_by_date" do
    subject(:task) do
      Rake::Task["submissions:redeliver_batches_by_date"]
    end

    let(:form_id) { 1 }
    let(:other_form_id) { 2 }
    let(:start_time) { "2024-01-02T00:00:00Z" }
    let(:end_time) { "2024-01-03T00:00:00Z" }
    let(:dry_run) { "false" }

    let!(:batched_submission) do
      create :submission,
             :sent,
             form_id:,
             created_at: Time.parse("2024-01-02T12:00:00Z"),
             reference: "ref1"
    end

    let(:another_batched_submission) do
      create :submission,
             :sent,
             form_id:,
             created_at: Time.parse("2024-01-01T13:00:00Z"),
             reference: "ref3"
    end

    let!(:daily_batch_delivery) do
      create :delivery,
             :daily_scheduled_delivery,
             :failed,
             submissions: [batched_submission],
             created_at: Time.parse("2024-01-02T02:00:00Z"),
             delivery_reference: "batch1"
    end

    let!(:weekly_batch_delivery) do
      create :delivery,
             :weekly_scheduled_delivery,
             :failed,
             submissions: [batched_submission, another_batched_submission],
             created_at: Time.parse("2024-01-02T02:00:00Z"),
             delivery_reference: "batch2"
    end

    let!(:next_day_batch_delivery) do
      submission = create :submission,
                          :sent,
                          form_id:,
                          created_at: Time.parse("2024-01-03T12:00:00Z"),
                          reference: "ref1"
      create :delivery,
             :daily_scheduled_delivery,
             :failed,
             submissions: [submission],
             created_at: Time.parse("2024-01-03T02:00:00Z"),
             delivery_reference: "batch-next-day"
    end

    let!(:other_form_batch_delivery) do
      submission = create :submission,
                          :sent,
                          form_id: other_form_id,
                          created_at: Time.parse("2024-01-02T12:00:00Z"),
                          reference: "ref2"
      create :delivery,
             :daily_scheduled_delivery,
             :failed,
             submissions: [submission],
             created_at: Time.parse("2024-01-02T02:00:00Z"),
             delivery_reference: "batch3"
    end

    context "with valid arguments" do
      let(:valid_args) { [form_id, start_time, end_time, dry_run] }

      it "enqueues matching daily batch delivery for re-delivery" do
        expect {
          task.invoke(*valid_args)
        }.to have_enqueued_job(SendSubmissionBatchJob).with(delivery: daily_batch_delivery)
      end

      it "enqueues matching weekly batch delivery for re-delivery" do
        expect {
          task.invoke(*valid_args)
        }.to have_enqueued_job(SendSubmissionBatchJob).with(delivery: weekly_batch_delivery).exactly(:once)
      end

      it "does not enqueue a batch delivery outside the time range" do
        expect {
          task.invoke(*valid_args)
        }.not_to have_enqueued_job(SendSubmissionBatchJob).with(delivery: next_day_batch_delivery)
      end

      it "does not enqueue another form's batch deliveries" do
        expect {
          task.invoke(*valid_args)
        }.not_to have_enqueued_job(SendSubmissionBatchJob).with(delivery: other_form_batch_delivery)
      end

      context "when dry_run is true" do
        let(:dry_run) { "true" }

        it "does not enqueue any jobs" do
          expect {
            task.invoke(*valid_args)
          }.not_to have_enqueued_job(SendSubmissionJob)
        end
      end

      context "when no submissions took place between the given times" do
        let(:valid_args) { [form_id, "2025-01-01T00:00:00Z", "2025-01-02T00:00:00Z", dry_run] }

        it "does not enqueue any jobs" do
          expect {
            task.invoke(*valid_args)
          }.not_to have_enqueued_job(SendSubmissionBatchJob)
        end
      end
    end

    context "with invalid arguments" do
      it "aborts when form_id is missing" do
        expect {
          task.invoke("", start_time, end_time, dry_run)
        }.to raise_error(SystemExit)
               .and output("usage: rake submissions:redeliver_batches_by_date[<form_id>,<start_timestamp>,<end_timestamp>,<dry_run>]\n").to_stderr
      end

      it "aborts when start_timestamp is missing" do
        expect {
          task.invoke(form_id, "", end_time, dry_run)
        }.to raise_error(SystemExit)
               .and output("usage: rake submissions:redeliver_batches_by_date[<form_id>,<start_timestamp>,<end_timestamp>,<dry_run>]\n").to_stderr
      end

      it "aborts when end_timestamp is missing" do
        expect {
          task.invoke(form_id, start_time, "", dry_run)
        }.to raise_error(SystemExit)
               .and output("usage: rake submissions:redeliver_batches_by_date[<form_id>,<start_timestamp>,<end_timestamp>,<dry_run>]\n").to_stderr
      end

      it "aborts when start_timestamp is invalid" do
        expect {
          task.invoke(form_id, "invalid-date", end_time, dry_run)
        }.to raise_error(SystemExit)
               .and output("Error: Invalid timestamp format. Use ISO 8601 format (e.g. '2024-01-01T00:00:00Z')\n").to_stderr
      end

      it "aborts when end_timestamp is invalid" do
        expect {
          task.invoke(form_id, start_time, "invalid-date", dry_run)
        }.to raise_error(SystemExit)
               .and output("Error: Invalid timestamp format. Use ISO 8601 format (e.g. '2024-01-01T00:00:00Z')\n").to_stderr
      end

      it "aborts when start_timestamp is after end_timestamp" do
        expect {
          task.invoke(form_id, "2024-01-02T00:00:00Z", "2024-01-01T00:00:00Z", dry_run)
        }.to raise_error(SystemExit)
               .and output("Error: Start timestamp must be before end timestamp\n").to_stderr
      end

      it "aborts when start_timestamp equals end_timestamp" do
        expect {
          task.invoke(form_id, start_time, start_time, dry_run)
        }.to raise_error(SystemExit)
               .and output("Error: Start timestamp must be before end timestamp\n").to_stderr
      end

      it "aborts when dry_run is an invalid value" do
        expect {
          task.invoke(form_id, start_time, start_time, "foo")
        }.to raise_error(SystemExit)
               .and output("usage: rake submissions:redeliver_batches_by_date[<form_id>,<start_timestamp>,<end_timestamp>,<dry_run>]\n").to_stderr
      end
    end
  end

  describe "submissions:file_answers:fix_missing_original_filenames" do
    subject(:task) do
      Rake::Task["submissions:file_answers:fix_missing_original_filenames"]
    end

    let(:submission) do
      create(:submission, form_document:, answers:, reference: "F008AR")
    end

    let(:form_document) do
      build(
        :form_document,
        start_page: "aB123z",
        steps: [
          build(
            :question_step,
            id: "aB123z",
            answer_type: "file",
            question_text: "Upload your evidence",
            position: "1",
          ),
        ],
      )
    end

    context "when original filename is missing" do
      let(:answers) do
        {
          "aB123z" => {
            "file" => nil,
            "original_filename" => "",
            "uploaded_file_key" => "#{Faker::Internet.uuid}.jpg",
            "filename_suffix" => "",
          },
        }
      end

      it "sets the original filename to the question text" do
        task.invoke(submission.reference)
        submission.reload
        expect(submission.answers["aB123z"]).to include(
          "original_filename" => "1-upload-your-evidence.jpg",
        )
      end
    end

    context "when original filename is present" do
      let(:answers) do
        {
          "aB123z" => {
            "file" => nil,
            "original_filename" => "my-test-picture.jpg",
            "uploaded_file_key" => "#{Faker::Internet.uuid}.jpg",
            "filename_suffix" => "",
          },
        }
      end

      it "does not modify the original filename" do
        task.invoke(submission.reference)
        submission.reload
        expect(submission.answers["aB123z"]).to include(
          "original_filename" => "my-test-picture.jpg",
        )
      end

      it "does not reschedule the submission" do
        task.invoke(submission.reference)
        expect(SendSubmissionJob).not_to have_been_enqueued
      end
    end

    context "when there is an optional file question" do
      let(:form_document) do
        build(
          :form_document,
          steps: [
            build(
              :question_step,
              id: "a",
              answer_type: "file",
              question_text: "Upload your evidence",
              position: "1",
              is_optional: true,
            ),
          ],
        )
      end

      context "and the question has been skipped" do
        let(:answers) do
          {
            "a" => {
              "file" => nil,
              "original_filename" => "",
              "uploaded_file_key" => nil,
              "filename_suffix" => "",
            },
          }
        end

        it "does not modify the original filename" do
          task.invoke(submission.reference)
          submission.reload
          expect(submission.answers["a"]).to include(
            "original_filename" => "",
          )
        end
      end
    end

    context "when there is more than one file upload question" do
      let(:form_document) do
        build(
          :form_document,
          start_page: "i",
          steps: [
            build(
              :question_step,
              id: "i",
              answer_type: "file",
              question_text: "Upload your evidence 1",
              position: "1",
            ),
            build(
              :question_step,
              id: "j",
              answer_type: "file",
              question_text: "Upload your evidence 2",
              position: "2",
            ),
            build(
              :question_step,
              id: "k",
              answer_type: "file",
              question_text: "Upload your evidence 2",
              position: "3",
            ),
            build(
              :question_step,
              id: "l",
              answer_type: "file",
              question_text: "Upload your evidence 4",
              position: "4",
              is_optional: true,
            ),
          ],
        )
      end

      let(:answers) do
        {
          "i" => {
            "file" => nil,
            "original_filename" => "",
            "uploaded_file_key" => "#{Faker::Internet.uuid}.jpg",
            "filename_suffix" => "",
          },
          "j" => {
            "file" => nil,
            "original_filename" => "",
            "uploaded_file_key" => "#{Faker::Internet.uuid}.jpg",
            "filename_suffix" => "",
          },
          "k" => {
            "file" => nil,
            "original_filename" => "my-test-picture.jpg",
            "uploaded_file_key" => "#{Faker::Internet.uuid}.jpg",
            "filename_suffix" => "",
          },
          "l" => {
            "file" => nil,
            "original_filename" => "",
            "uploaded_file_key" => nil,
            "filename_suffix" => "",
          },
        }
      end

      it "fixes all answers missing original filename" do
        task.invoke(submission.reference)
        submission.reload
        expect(submission.answers).to match({
          "i" => a_hash_including("original_filename" => "1-upload-your-evidence-1.jpg"),
          "j" => a_hash_including("original_filename" => "2-upload-your-evidence-2.jpg"),
          "k" => a_hash_including("original_filename" => "my-test-picture.jpg"),
          "l" => a_hash_including("original_filename" => ""),
        })
      end
    end
  end
end
