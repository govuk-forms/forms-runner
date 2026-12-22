require "rails_helper"

RSpec.describe FormSubmissionService, :capture_logging do
  include ActiveJob::TestHelper

  subject(:service) { described_class.call(current_context:, email_confirmation_input:, mode:) }

  let(:mode) { Mode.new }
  let(:confirmation_email_address) { "testing@gov.uk" }
  let(:email_confirmation_input) { build :email_confirmation_input_opted_in, confirmation_email_address: }
  let(:form) { Form.new(form_document) }
  let(:welsh_form) { Form.new(welsh_form_document) }

  let(:form_document) do
    build(
      :form_document,
      form_id: 1,
      name: "Form 1",
      what_happens_next_markdown:,
      support_email:,
      support_phone:,
      support_url:,
      support_url_text:,
      submission_email:,
      payment_url:,
      steps:,
      language: "en",
      delivery_configurations:,
      version: form_version,
    )
  end
  let(:document_json) { form_document.as_json }
  let(:form_version) { 1111 }

  let(:welsh_form_document) do
    build(
      :form_document,
      form_id: 1,
      name: "Welsh Form 1",
      what_happens_next_markdown:,
      support_email:,
      support_phone:,
      support_url:,
      support_url_text:,
      submission_email:,
      payment_url:,
      steps:,
      language: "cy",
      version: form_version,
    )
  end
  let(:welsh_document_json) { welsh_form_document.as_json }

  let(:steps) { [build(:question_step, id: 2, answer_type: "text")] }
  let(:what_happens_next_markdown) { "We usually respond to applications within 10 working days." }
  let(:support_email) { Faker::Internet.email(domain: "example.gov.uk") }
  let(:support_phone) { Faker::Lorem.paragraph(sentence_count: 2, supplemental: true, random_sentences_to_add: 4) }
  let(:support_url) { Faker::Internet.url(host: "gov.uk") }
  let(:support_url_text) { Faker::Lorem.sentence(word_count: 1, random_words_to_add: 4) }
  let(:payment_url) { nil }
  let(:submission_email) { "testing@gov.uk" }
  let(:delivery_configurations) { [build(:delivery_configuration, :immediate_email)] }

  let(:reference) { Faker::Alphanumeric.alphanumeric(number: 8).upcase }
  let(:submission_uuid) { SecureRandom.uuid }

  let(:step) { OpenStruct.new({ question_text: "What is the meaning of life?", show_answer_in_email: "42" }) }
  let(:all_steps) { [step] }
  let(:journey) { instance_double(Flow::Journey, completed_steps: all_steps, all_steps:, completed_file_upload_questions:) }
  let(:completed_file_upload_questions) { [] }
  let(:answers) do
    {
      "1" => {
        selection: "Option 1",
      },
      "2" => {
        text: "Example text",
      },
    }
  end
  let(:submission_locale) { :en }
  let(:wants_copy_of_answers) { false }
  let(:copy_of_answers_email_address) { nil }
  let(:will_send_copy_of_answers) { wants_copy_of_answers && copy_of_answers_email_address.present? }
  let(:current_context) do
    instance_double(Flow::Context, form:, journey:, completed_steps: all_steps, answers:,
                                   submission_locale:,
                                   get_submission_uuid: submission_uuid,
                                   generate_submission_reference: reference,
                                   wants_copy_of_answers?: wants_copy_of_answers,
                                   get_copy_of_answers_email_address: copy_of_answers_email_address,
                                   will_send_copy_of_answers?: will_send_copy_of_answers)
  end

  before do
    allow(ReferenceNumberService).to receive(:generate).and_return(reference)

    ActiveResource::HttpMock.respond_to do |mock|
      mock.get "/api/v3/forms/1/delivery-configurations/draft", {}, form.delivery_configurations.to_json, 200
      mock.get "/api/v3/forms/1/delivery-configurations/current", {}, form.delivery_configurations.to_json, 200
    end
  end

  describe "#submit" do
    it "generates a submission reference and stores it in the context" do
      service.submit
      expect(Submission.last.reference).to eq reference
      expect(current_context).to have_received(:generate_submission_reference).once
    end

    context "when the form has an uploaded file" do
      let(:file_question) { instance_double(Question::File, extend_life: nil) }
      let(:completed_file_upload_questions) { [file_question] }

      it "extends the life of the file" do
        service.submit

        expect(file_question).to have_received(:extend_life)
      end

      context "when extending the life of the file fails" do
        before do
          allow(file_question).to receive(:extend_life).and_raise(Aws::S3::Errors::ServiceError.new(nil, "S3 is down"))
        end

        it "does not create a submission" do
          expect { service.submit }
            .to not_change(Submission, :count)
                  .and raise_error(Aws::S3::Errors::ServiceError)
        end
      end
    end

    context "when the user saved their progress before submitting" do
      let!(:saved_progress) do
        create(:incomplete_submission, user_id: "one-login-sub", form_id: 1, answers:, submission_uuid:)
      end
      let!(:saved_progress_with_other_uuid) do
        create(:incomplete_submission, user_id: "one-login-sub", form_id: 1, answers:, mode: "preview-draft")
      end

      it "deletes the saved progress so it cannot be continued again" do
        service.submit

        expect(IncompleteSubmission.exists?(saved_progress.id)).to be false
      end

      it "keeps saved progress for the form in other submission_uuid" do
        service.submit

        expect(IncompleteSubmission.exists?(saved_progress_with_other_uuid.id)).to be true
      end

      context "and the submission fails" do
        before do
          ActiveResource::HttpMock.respond_to do |mock|
            mock.get "/api/v3/forms/1/delivery-configurations/current", {}, "Error", 500
          end
        end

        it "keeps the saved progress" do
          expect { service.submit }.to raise_error(ActiveResource::ServerError)

          expect(IncompleteSubmission.exists?(saved_progress.id)).to be true
        end
      end

      context "and deleting the saved progress fails" do
        before do
          allow(IncompleteSubmission).to receive(:find_by).and_raise(ActiveRecord::ConnectionFailed)
        end

        it "does not save the submission or its deliveries" do
          expect { service.submit }
            .to raise_error(ActiveRecord::ConnectionFailed)
            .and(not_change(Submission, :count))
            .and(not_change(Delivery, :count))
        end
      end
    end

    it "stores the submission uuid from the session on the submission" do
      service.submit
      expect(Submission.last.submission_uuid).to eq submission_uuid
    end

    it "does not send an event to Sentry" do
      allow(Sentry).to receive(:capture_message)

      service.submit

      expect(Sentry).not_to have_received(:capture_message).with("Attempted to save a submission without a submission_uuid", anything)
    end

    context "when there is no submission_uuid in the session" do
      let(:submission_uuid) { nil }

      before do
        allow(Sentry).to receive(:capture_message)
      end

      it "sends an error to Sentry including the submission reference" do
        service.submit

        expect(Sentry).to have_received(:capture_message).with("Attempted to save a submission without a submission_uuid", extra: {
          submission_reference: reference,
        })
      end

      it "logs an error" do
        service.submit

        expect(log_lines).to include(
          hash_including(
            "level" => "ERROR",
            "message" => "Attempted to save a submission without a submission_uuid",
          ),
        )
      end

      it "still creates the submission" do
        expect { service.submit }.to change(Submission, :count).by(1)

        expect(Submission.last.submission_uuid).to be_nil
      end

      it "still enqueues the delivery" do
        service.submit

        expect(enqueued_jobs.map { |job| job["job_class"] }).to include("SendSubmissionJob")
      end
    end

    context "when enqueuing a delivery raises an unexpected error" do
      before do
        allow(SendSubmissionJob).to receive(:perform_later).and_raise(StandardError, "Unexpected error")
      end

      it "does not save the submission or its deliveries" do
        expect { service.submit }
          .to raise_error(StandardError, "Unexpected error")
          .and(not_change(Submission, :count))
          .and(not_change(Delivery, :count))
      end
    end

    context "when a submission with the same submission_uuid already exists" do
      let(:existing_reference) { "EXISTING" }
      let(:existing_answers) { answers }
      let(:existing_form_id) { form.id }
      let(:existing_mode) { mode.to_s }
      let!(:existing_submission) do
        create(:submission, submission_uuid:, reference: existing_reference, form_id: existing_form_id,
                            mode: existing_mode, answers: existing_answers)
      end

      before do
        allow(current_context).to receive(:set_submission_reference)
      end

      context "and it has the same answers" do
        it "does not create another submission" do
          expect { service.submit }.not_to change(Submission, :count)
        end

        it "does not enqueue any jobs" do
          service.submit

          expect(enqueued_jobs).to be_empty
        end

        it "does not record a submission metric" do
          allow(Metrics).to receive(:record_submission)

          service.submit

          expect(Metrics).not_to have_received(:record_submission)
        end

        it "stores the reference of the existing submission in the context" do
          service.submit

          expect(current_context).to have_received(:set_submission_reference).with(existing_reference)
        end

        it "logs that the duplicate submission was ignored" do
          service.submit

          expect(log_lines).to include(
            hash_including(
              "message" => "Ignored duplicate submission request because a submission with the same submission_uuid and answers already exists",
              "duplicate_submission_reference" => reference,
            ),
          )
        end

        it "sets the existing submission reference in the logging context" do
          service.submit

          expect(CurrentRequestLoggingAttributes.submission_reference).to eq existing_reference
        end

        it "does not change the existing submission" do
          expect { service.submit }.not_to(change { existing_submission.reload.attributes })
        end
      end

      context "and it has different answers" do
        let(:existing_answers) { { "1" => { selection: "Option 2" } } }

        it "raises the error" do
          expect { service.submit }.to raise_error(ActiveRecord::RecordNotUnique)
          expect(current_context).not_to have_received(:set_submission_reference)
        end
      end

      context "and it is for a different form" do
        let(:existing_form_id) { 2 }

        it "raises the error" do
          expect { service.submit }.to raise_error(ActiveRecord::RecordNotUnique)
        end
      end

      context "and it is for a different mode" do
        let(:existing_mode) { "preview-draft" }

        it "raises the error" do
          expect { service.submit }.to raise_error(ActiveRecord::RecordNotUnique)
        end
      end
    end

    context "when a submission with the same reference already exists" do
      let(:references) { %w[EXISTING NEWREF] }

      let(:existing_reference) { references.first }
      let(:existing_submission_uuid) { SecureRandom.uuid }
      let(:existing_answers) { { "1" => { selection: "Option 2" } } }
      let(:existing_form_id) { 2 }
      let(:existing_mode) { "form" }
      let!(:existing_submission) do
        create(
          :submission,
          reference: existing_reference,
          submission_uuid: existing_submission_uuid,
          form_id: existing_form_id,
          mode: existing_mode,
          answers: existing_answers,
        )
      end

      before do
        allow(current_context).to receive(:generate_submission_reference).and_return(*references)
        allow(current_context).to receive(:set_submission_reference)
      end

      shared_examples "it ignores the submission" do
        it "does not create another submission" do
          expect { service.submit }.not_to change(Submission, :count)
        end

        it "does not enqueue any jobs" do
          service.submit

          expect(enqueued_jobs).to be_empty
        end

        it "does not record a submission metric" do
          allow(Metrics).to receive(:record_submission)

          service.submit

          expect(Metrics).not_to have_received(:record_submission)
        end

        it "logs that the duplicate submission was ignored" do
          service.submit

          expect(log_lines).to include(
            hash_including(
              "message" => "Ignored duplicate submission request because a submission with the same reference, submission_uuid and answers already exists",
              "duplicate_submission_reference" => existing_reference,
            ),
          )
        end

        it "sets the existing submission reference in the logging context" do
          service.submit

          expect(CurrentRequestLoggingAttributes.submission_reference).to eq existing_reference
        end

        it "does not change the existing submission" do
          expect { service.submit }.not_to(change { existing_submission.reload.attributes })
        end
      end

      shared_examples "it generates a new reference" do
        it "generates a new reference" do
          expect { service.submit }.not_to raise_error

          expect(current_context).to have_received(:generate_submission_reference).twice
        end

        it "sets the new submission reference in the logging context" do
          service.submit

          expect(CurrentRequestLoggingAttributes.submission_reference).to eq references.last
        end

        it "logs that there was a clash" do
          service.submit

          expect(log_lines).to include(
            hash_including(
              "message" => "Re-generated reference because another submission with the same reference already exists",
              "duplicate_submission_reference" => existing_reference,
            ),
          )
        end

        it "saves the submission data" do
          freeze_time do
            expect { service.submit }
              .to change(Submission, :count).by(1)

            expect(Submission.last).to have_attributes(
              answers: answers.deep_stringify_keys,
              form_document: document_json,
              form_id: form.id,
              form_version:,
              mode: mode.to_s,
              reference: references.last,
              submission_locale: "en",
              welsh_form_document: nil,
            )
          end
        end

        it "creates a delivery record for the submission" do
          expect { service.submit }
            .to change(Delivery, :count).by(1)

          delivery = Submission.last.deliveries.sole
          expect(delivery).to have_attributes(
            delivery_method: "email",
            delivery_reference: nil,
            delivery_schedule: "immediate",
            formats: [],
            last_attempt_at: nil,
          )
        end

        it "enqueues a job to send the submission" do
          expect { service.submit }
            .to have_enqueued_job.on_queue("submissions")
        end

        it "records a submission count metric" do
          expect(Metrics)
            .to receive(:record_submission)
            .with(
              form_id: form.id,
              form_name: form.name,
              mode:,
            )

          service.submit
        end

        it "does not change the existing submission" do
          expect { service.submit }.not_to(change { existing_submission.reload.attributes })
        end
      end

      context "and it is a duplicate of the same form submission" do
        let(:existing_answers) { answers }
        let(:existing_form_id) { form.id }
        let(:existing_mode) { mode.to_s }
        let(:existing_submission_uuid) { submission_uuid }

        include_examples "it ignores the submission"
      end

      context "and it has different submission_uuid and answers" do
        let(:existing_answers) { { "1" => { selection: "Option 2" } } }

        include_examples "it generates a new reference"
      end

      context "and it is for a different form" do
        let(:existing_form_id) { 2 }

        include_examples "it generates a new reference"
      end

      context "and it is for a different mode" do
        let(:existing_mode) { "preview-draft" }

        include_examples "it generates a new reference"
      end

      context "when the random number generator is broken" do
        let(:references) { %w[EXISTING] }

        it "does not create an infinite loop" do
          expect { service.submit }
            .to raise_error(ActiveRecord::RecordNotUnique)

          expect(current_context).to have_received(:generate_submission_reference).at_most(4).times
        end
      end
    end

    it "includes the submission reference in the logging context" do
      service.submit
      expect(log_line["submission_reference"]).to eq(reference)
    end

    it "records a submission count metric" do
      expect(Metrics).to receive(:record_submission).with(
        form_id: form.id,
        form_name: form.name,
        mode:,
      )

      service.submit
    end

    shared_examples "logging" do
      it "logs submission" do
        allow(LogEventService).to receive(:log_submit).once

        service.submit

        expect(LogEventService).to have_received(:log_submit).with(
          current_context,
          requested_email_confirmation: true,
          preview: mode.preview?,
        )
      end
    end

    describe "submitting the form to the processing team" do
      context "when the submission type is webhook" do
        let(:delivery_configurations) do
          [build(:delivery_configuration, delivery_method: "webhook", delivery_schedule: "immediate", formats: %w[json], webhook_url: "https://example.com/webhook")]
        end

        it "enqueues a job to send the submission to the webhook" do
          assert_enqueued_with(job: SendWebhookSubmissionJob) do
            service.submit
          end
        end

        it "saves the webhook URL on the delivery" do
          service.submit

          expect(Submission.last.deliveries.sole).to have_attributes(
            delivery_method: "webhook",
            delivery_schedule: "immediate",
            formats: %w[json],
            webhook_url: "https://example.com/webhook",
          )
        end

        it "sets the delivery reference to a message ID" do
          service.submit

          expect(Submission.last.deliveries.sole.delivery_reference).to match(/\Amsg_\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/)
        end
      end

      context "when the submission type is s3" do
        let(:delivery_configurations) { [build(:delivery_configuration, :immediate_s3, formats: %w[csv])] }

        it "enqueues a job to send the submission to S3" do
          assert_enqueued_with(job: SendS3SubmissionJob) do
            service.submit
          end
        end

        it "saves the submission data" do
          freeze_time do
            expect {
              service.submit
            }.to change(Submission, :count).by(1)
                                           .and change(Delivery, :count).by(1)

            expect(Submission.last).to have_attributes(reference:, form_id: form.id, answers: answers.deep_stringify_keys,
                                                       mode: "form", form_document: document_json,
                                                       submission_locale: "en", created_at: Time.zone.now)

            expect(Submission.last.deliveries.sole).to have_attributes(
              delivery_reference: nil,
              last_attempt_at: nil,
              delivery_method: "s3",
              delivery_schedule: "immediate",
              formats: %w[csv],
            )
          end
        end

        context "when the request for the delivery configuration fails" do
          before do
            ActiveResource::HttpMock.respond_to do |mock|
              mock.get "/api/v3/forms/1/delivery-configurations/current", {}, "Error", 500
            end
          end

          it "does not record a submission count metric" do
            expect(Metrics).not_to receive(:record_submission)

            expect { service.submit }.to raise_error(StandardError)
          end

          it "does not save the submission and raises the original error" do
            expect { service.submit }
              .to not_change(Submission, :count)
                    .and not_change(Delivery, :count)
                           .and raise_error(ActiveResource::ServerError)
          end
        end

        context "when the job fails to enqueue" do
          let(:enqueue_error) { nil }

          before do
            allow(SendS3SubmissionJob).to receive(:perform_later).and_yield(instance_double(SendS3SubmissionJob, successfully_enqueued?: false, enqueue_error:))
          end

          it "does not record a submission count metric" do
            expect(Metrics).not_to receive(:record_submission)

            expect { service.submit }.to raise_error(StandardError)
          end

          context "and there is no enqueue error" do
            it "raises an error" do
              expect { service.submit }
                .to not_change(Submission, :count)
                      .and not_change(Delivery, :count)
                             .and raise_error(StandardError, "Failed to enqueue delivery for method s3 for submission with reference #{reference}. The submission was deleted, so the user can retry.")
            end
          end

          context "and there is an enqueue error" do
            let(:enqueue_error) { ActiveJob::EnqueueError.new("An error occurred enqueueing job") }

            it "raises an error" do
              expect { service.submit }
                .to not_change(Submission, :count)
                      .and not_change(Delivery, :count)
                             .and raise_error(StandardError, "Failed to enqueue delivery for method s3 for submission with reference #{reference}. The submission was deleted, so the user can retry. Error: An error occurred enqueueing job")
            end
          end
        end

        include_examples "logging"
      end

      context "when the submission type is email" do
        let(:delivery_configurations) { [build(:delivery_configuration, :immediate_email, formats: %w[json])] }

        let(:aws_ses_submission_service_spy) { instance_double(SubmissionService) }
        let(:mail_message_id) { "1234" }

        before do
          allow(Flow::Journey).to receive(:new)

          allow(SubmissionService).to receive(:new).and_return(aws_ses_submission_service_spy)
          allow(aws_ses_submission_service_spy).to receive(:submit).and_return(mail_message_id)
        end

        it "enqueues a job to send the submission" do
          allow(Api::V3::FormDocumentRepository).to receive(:find_by_version)
            .with(form_id: form.id, version: form_version)
            .and_return(Api::V3::FormDocumentResource.new(document_json))

          assert_enqueued_with(job: SendSubmissionJob) do
            service.submit
          end

          expect(aws_ses_submission_service_spy).not_to have_received(:submit)

          perform_enqueued_jobs

          expect(aws_ses_submission_service_spy).to have_received(:submit)
        end

        it "saves the submission data" do
          expect {
            service.submit
          }.to change(Submission, :count).by(1)
                                         .and change(Delivery, :count).by(1)

          expect(Submission.last).to have_attributes(reference:,
                                                     form_id: form.id,
                                                     answers: answers.deep_stringify_keys,
                                                     mode: "form",
                                                     form_document: document_json,
                                                     form_version: 1111,
                                                     welsh_form_document: nil,
                                                     submission_locale: "en")
        end

        it "creates a delivery record for the submission" do
          expect {
            service.submit
          }.to change(Delivery, :count).by(1)

          delivery = Submission.last.deliveries.sole
          expect(delivery.delivery_reference).to be_nil
          expect(delivery.last_attempt_at).to be_nil
          expect(delivery.delivery_method).to eq "email"
          expect(delivery.delivery_schedule).to eq "immediate"
          expect(delivery.formats).to eq %w[json]
        end

        context "when the job fails to enqueue" do
          let(:enqueue_error) { nil }

          before do
            allow(SendSubmissionJob).to receive(:perform_later).and_yield(instance_double(SendSubmissionJob, successfully_enqueued?: false, enqueue_error:))
          end

          it "does not record a submission count metric" do
            expect(Metrics).not_to receive(:record_submission)

            expect { service.submit }.to raise_error(StandardError)
          end

          context "and there is no enqueue error" do
            it "raises an error" do
              expect { service.submit }
                .to not_change(Submission, :count)
                      .and not_change(Delivery, :count)
                             .and raise_error(StandardError, "Failed to enqueue delivery for method email for submission with reference #{reference}. The submission was deleted, so the user can retry.")
            end
          end

          context "and there is an enqueue error" do
            let(:enqueue_error) { ActiveJob::EnqueueError.new("An error occurred enqueueing job") }

            it "raises an error" do
              expect { service.submit }
                .to not_change(Submission, :count)
                      .and not_change(Delivery, :count)
                             .and raise_error(StandardError, "Failed to enqueue delivery for method email for submission with reference #{reference}. The submission was deleted, so the user can retry. Error: An error occurred enqueueing job")
            end
          end
        end

        context "when the form is being previewed" do
          let(:mode) { Mode.new("preview-draft") }

          context "and the form has a submission email address" do
            it "creates a delivery and enqueues a job to send the submission" do
              assert_enqueued_with(job: SendSubmissionJob) do
                expect { service.submit }.to change(Delivery, :count).by(1)
              end
            end
          end

          context "and the form does not have a submission email address" do
            let(:submission_email) { nil }

            it "saves the submission without creating a delivery" do
              expect { service.submit }
                .to change(Submission, :count).by(1)
                .and not_change(Delivery, :count)
            end

            it "does not enqueue a job to send the submission" do
              service.submit
              expect(SendSubmissionJob).not_to have_been_enqueued
            end

            it "logs that the delivery was not created" do
              service.submit
              expect(log_lines).to include(hash_including(
                                             "level" => "INFO",
                                             "message" => "Not creating an email delivery for preview submission, as the submission email address has not been set",
                                           ))
            end
          end
        end

        include_examples "logging"
      end

      context "when the form has both email and s3 delivery configurations" do
        let(:email_confirmation_input) { build :email_confirmation_input }
        let(:delivery_configurations) do
          [
            build(:delivery_configuration, :immediate_email),
            build(:delivery_configuration, :immediate_s3),
            build(:delivery_configuration, :daily_email), # will be ignored
          ]
        end

        it "enqueues jobs to send by both email and s3" do
          service.submit
          enqueued_jobs = ActiveJob::Base.queue_adapter.enqueued_jobs
          expect(enqueued_jobs.size).to eq(2)
          expect(enqueued_jobs).to include(hash_including(job: SendSubmissionJob))
          expect(enqueued_jobs).to include(hash_including(job: SendS3SubmissionJob))
        end

        context "and there is an enqueue error with the first job" do
          before do
            enqueue_error = ActiveJob::EnqueueError.new("An error occurred enqueueing job")
            allow(SendSubmissionJob).to receive(:perform_later).and_yield(instance_double(SendSubmissionJob, successfully_enqueued?: false, enqueue_error:))
          end

          it "raises an error and destroys the submission and delivery" do
            expect { service.submit }
              .to not_change(Submission, :count)
                    .and not_change(Delivery, :count)
                           .and raise_error(StandardError, "Failed to enqueue delivery for method email for submission with reference #{reference}. The submission was deleted, so the user can retry. Error: An error occurred enqueueing job")
          end
        end

        context "and there is an enqueue error with the second job" do
          before do
            enqueue_error = ActiveJob::EnqueueError.new("An error occurred enqueueing job")
            allow(SendS3SubmissionJob).to receive(:perform_later).and_yield(instance_double(SendS3SubmissionJob, successfully_enqueued?: false, enqueue_error:))
          end

          it "does not delete the submission or delivery" do
            expect { service.submit }
              .to change(Submission, :count).by(1)
                                            .and change(Delivery, :count).by(2)
          end

          it "updates the delivery to failed" do
            service.submit
            delivery = Submission.last.deliveries.find_by(delivery_method: "s3")
            expect(delivery.failed_at).not_to be_nil
            expect(delivery.failure_reason).to eq("enqueue_failed")
          end

          it "sends an event to Sentry" do
            allow(Sentry).to receive(:capture_message)
            service.submit
            expect(Sentry).to have_received(:capture_message).with("Failed to enqueue submission delivery. Some delivery methods were successfully enqueued, so this delivery needs to be re-attempted by running a rake task", extra: {
              delivery_id: Delivery.last.id,
              delivery_method: "s3",
              submission_reference: reference,
              enqueue_error: "An error occurred enqueueing job",
            })
          end

          it "logs an error" do
            allow(Rails.logger).to receive(:error)
            service.submit
            expect(Rails.logger).to have_received(:error).with("Failed to enqueue submission delivery. Some delivery methods were successfully enqueued, so this delivery needs to be re-attempted by running a rake task", {
              delivery_id: Delivery.last.id,
              delivery_method: "s3",
              enqueue_error: "An error occurred enqueueing job",
            })
          end
        end
      end

      context "when the form has no immediate delivery configurations" do
        let(:delivery_configurations) { [build(:delivery_configuration, :daily_email)] }

        context "when the mode is live" do
          it "raises an error" do
            expect { service.submit }
              .to not_change(Submission, :count)
                    .and not_change(Delivery, :count)
                           .and raise_error(StandardError, "Form id(#{form.id}) has no immediate delivery configurations")
          end
        end

        context "when form being submitted is from previewed form" do
          let(:mode) { Mode.new("preview-draft") }

          it "does not raise an error" do
            expect { service.submit }.not_to raise_error
          end
        end
      end

      context "when form being submitted is from previewed form" do
        let(:mode) { Mode.new("preview-live") }

        include_examples "logging"
      end

      describe "validations" do
        context "when current context has no completed steps (i.e questions/answers)" do
          let(:current_context) { OpenStruct.new(form:, steps: []) }
          let(:result) { service.submit }

          it "raises an error" do
            expect { result }.to raise_error("Form id(1) has no completed steps i.e questions/answers to submit")
          end
        end
      end

      context "when Welsh has been used to complete the form" do
        let(:submission_locale) { :cy }

        before do
          ActiveResource::HttpMock.respond_to do |mock|
            mock.get "/api/v2/forms/1/live?language=cy", {}, welsh_form_document.to_json, 200
            mock.get "/api/v3/forms/1/delivery-configurations/current", {}, delivery_configurations.to_json, 200
          end
        end

        it "fetches the Welsh form" do
          service.submit
          expect(ActiveResource::HttpMock.requests).to include ActiveResource::Request.new(:get, "/api/v2/forms/1/live?language=cy")
        end

        it "saves the submission data including the Welsh version of the form" do
          expect {
            service.submit
          }.to change(Submission, :count).by(1)

          expect(Submission.last.form_document["language"]).to eq("en")
          expect(Submission.last.form_document["name"]).to eq("Form 1")
          expect(Submission.last.welsh_form_document["language"]).to eq("cy")
          expect(Submission.last.welsh_form_document["name"]).to eq("Welsh Form 1")
        end
      end

      context "when form is not in english" do
        let(:form) { welsh_form }

        before do
          ActiveResource::HttpMock.respond_to do |mock|
            mock.get "/api/v2/forms/1/live", {}, document_json.to_json, 200
            mock.get "/api/v3/forms/1/delivery-configurations/current", {}, delivery_configurations.to_json, 200
          end
        end

        it "fetches the default language form" do
          service.submit
          expect(ActiveResource::HttpMock.requests).to include ActiveResource::Request.new(:get, "/api/v2/forms/1/live")
        end

        it "saves the submission data with the English version of the form" do
          expect {
            service.submit
          }.to change(Submission, :count).by(1)

          expect(Submission.last.form_document["language"]).to eq("en")
          expect(Submission.last.form_document["name"]).to eq("Form 1")
        end

        context "when Welsh has been used to complete the form" do
          let(:submission_locale) { :cy }

          it "saves the original Welsh version of the form on the submission" do
            expect {
              service.submit
            }.to change(Submission, :count).by(1)

            expect(Submission.last.welsh_form_document["language"]).to eq("cy")
            expect(Submission.last.welsh_form_document["name"]).to eq("Welsh Form 1")
          end
        end
      end
    end

    describe "sending the confirmation email to the user" do
      context "when the user has not asked for a copy of their answers" do
        it "enqueues a job to send the confirmation email without a copy of the answers" do
          assert_enqueued_with(job: SendConfirmationEmailJob) do
            service.submit
          end

          args = enqueued_jobs.last["arguments"].first

          expect(args).to include(
            "submission" => hash_including("_aj_globalid"),
            "confirmation_email_address" => confirmation_email_address,
            "include_copy_of_answers" => false,
          )
        end

        context "when the confirmation email job fails to enqueue" do
          let(:enqueue_error) { nil }

          before do
            allow(SendConfirmationEmailJob).to receive(:perform_later).and_yield(instance_double(SendConfirmationEmailJob, successfully_enqueued?: false, enqueue_error:))
            allow(Sentry).to receive(:capture_message)
            allow(Rails.logger).to receive(:error)
          end

          context "and there is no enqueue error" do
            it "does not raise an error" do
              expect { service.submit }.to change(Submission, :count).by(1)
            end

            it "sends an error to Sentry including the submission reference" do
              service.submit

              expect(Sentry).to have_received(:capture_message).with("Failed to enqueue confirmation email", extra: {
                enqueue_error: nil,
                submission_reference: reference,
              })
            end

            it "logs the error" do
              service.submit

              expect(Rails.logger).to have_received(:error).with("Failed to enqueue confirmation email", {
                enqueue_error: nil,
              })
            end
          end

          context "and there is an enqueue error" do
            let(:enqueue_error) { ActiveJob::EnqueueError.new("An error occurred enqueueing job") }

            it "does not raise an error" do
              expect { service.submit }.to change(Submission, :count).by(1)
            end

            it "sends the enqueue error to Sentry" do
              service.submit

              expect(Sentry).to have_received(:capture_message).with("Failed to enqueue confirmation email", extra: {
                enqueue_error: "An error occurred enqueueing job",
                submission_reference: reference,
              })
            end
          end
        end

        context "when the to email address is rejected by ActionMailer" do
          let(:confirmation_email_address) { "rejected-email@gov.uk\n" }

          it "raises a ConfirmationEmailToAddressError" do
            expect {
              service.submit
            }.to raise_error(FormSubmissionService::ConfirmationEmailToAddressError)
          end

          it "sends an error to Sentry" do
            expect(Sentry).to receive(:capture_message).with("ActionMailer error for To email address in confirmation email", {
              extra: {
                action_mailer_error: /Mail::AddressList can not parse |r\*\*\*\*\*\*\*-e\*\*\*\*(at)g\*\*.u\*\n|: Only able to parse up to "r\*\*\*\*\*\*\*-e\*\*\*\*@g\*\*.u\*\\/,
              },
            })
            service.submit
          rescue FormSubmissionService::ConfirmationEmailToAddressError
            nil
          end

          it "does not queue sending the submission email" do
            assert_no_enqueued_jobs do
              service.submit
            rescue FormSubmissionService::ConfirmationEmailToAddressError
              nil
            end
          end
        end
      end

      context "when user does not want a confirmation email" do
        let(:email_confirmation_input) { build :email_confirmation_input }

        it "does not call SubmissionConfirmationMailer" do
          allow(SubmissionConfirmationMailer).to receive(:submission_confirmation_email)
          service.submit
          expect(SubmissionConfirmationMailer).not_to have_received(:submission_confirmation_email)
        end
      end

      context "when the user has asked for a copy of their answers" do
        let(:wants_copy_of_answers) { true }
        let(:copy_of_answers_email_address) { "copy-of-answers@example.com" }
        let(:email_confirmation_input) { build :email_confirmation_input }

        it "enqueues a job to send the confirmation email to the copy of answers email with a copy of the answers" do
          assert_enqueued_with(job: SendConfirmationEmailJob) do
            service.submit
          end

          args = enqueued_jobs.last["arguments"].first

          expect(args).to include(
            "submission" => hash_including("_aj_globalid"),
            "confirmation_email_address" => copy_of_answers_email_address,
            "include_copy_of_answers" => true,
          )
        end
      end
    end
  end
end
