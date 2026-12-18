require "rails_helper"

RSpec.describe Submission, type: :model do
  describe "scopes" do
    describe ".for_form_and_mode" do
      let(:form_id) { 101 }
      let!(:form_and_mode_submission) { create(:submission, form_id:, mode: "form") }

      before do
        create(:submission, form_id: 5, mode: "form")
        create(:submission, form_id:, mode: "preview-live")
      end

      it "returns only submissions for the given form and mode" do
        submissions = described_class.for_form_and_mode(form_id, "form")
        expect(submissions.size).to eq(1)
        expect(submissions).to contain_exactly(form_and_mode_submission)
      end
    end

    describe ".on_day" do
      context "when the date is around the start of BST" do
        # London local date 2025-03-29 => UTC 2025-03-29 00:00:00..2025-03-29 23:59:59
        let!(:start_of_gmt_day_submission) { create(:submission, created_at: Time.utc(2025, 3, 29, 0, 0, 0)) }
        let!(:end_of_gmt_day_submission) { create(:submission, created_at: Time.utc(2025, 3, 29, 23, 59, 59)) }

        # London local date 2025-03-30 => UTC 2025-03-30 00:00:00..2025-03-30 22:59:59
        let!(:start_of_change_day_submission) { create(:submission, created_at: Time.utc(2025, 3, 30, 0, 0, 0)) }
        let!(:end_of_change_day_submission) { create(:submission, created_at: Time.utc(2025, 3, 30, 22, 59, 59)) }

        # London local date 2025-03-31 => UTC 2025-03-30 23:00:00..2025-03-31 22:59:59
        let!(:start_of_bst_day_submission) { create(:submission, created_at: Time.utc(2025, 3, 30, 23, 0, 0)) }
        let!(:end_of_bst_day_submission) { create(:submission, created_at: Time.utc(2025, 3, 31, 22, 59, 59)) }
        let(:date) { Date.new(2022, 6, 1) }

        it "returns submissions on the day before the clocks change" do
          submissions = described_class.on_day(Date.new(2025, 3, 29))
          expect(submissions.size).to eq(2)
          expect(submissions).to contain_exactly(start_of_gmt_day_submission, end_of_gmt_day_submission)
        end

        it "returns submissions on the day of the clocks change" do
          submissions = described_class.on_day(Date.new(2025, 3, 30))
          expect(submissions.size).to eq(2)
          expect(submissions).to contain_exactly(start_of_change_day_submission, end_of_change_day_submission)
        end

        it "returns submissions on the day after the clocks change" do
          submissions = described_class.on_day(Date.new(2025, 3, 31))
          expect(submissions.size).to eq(2)
          expect(submissions).to contain_exactly(start_of_bst_day_submission, end_of_bst_day_submission)
        end
      end

      context "when the date is around the end of BST" do
        # London local date 2025-10-25 => UTC 2025-10-24 23:00:00..2025-10-25 22:59:59
        let!(:start_of_bst_day_submission) { create(:submission, created_at: Time.utc(2025, 10, 24, 23, 0, 0)) }
        let!(:end_of_bst_day_submission) { create(:submission, created_at: Time.utc(2025, 10, 25, 22, 59, 59)) }

        # London local date 2025-10-26 => UTC 2025-10-25 23:00:00..2025-10-26 23:59:59
        let!(:start_of_change_day_submission) { create(:submission, created_at: Time.utc(2025, 10, 25, 23, 0, 0)) }
        let!(:end_of_change_day_submission) { create(:submission, created_at: Time.utc(2025, 10, 26, 23, 59, 59)) }

        # London local date 2025-10-27 => UTC 2025-10-27 00:00:00..2025-10-27 23:59:59
        let!(:start_of_gmt_day_submission) { create(:submission, created_at: Time.utc(2025, 10, 27, 0, 0, 0)) }
        let!(:end_of_gmt_day_submission) { create(:submission, created_at: Time.utc(2025, 10, 27, 23, 59, 59)) }

        it "returns submissions on the day before the clocks change" do
          submissions = described_class.on_day(Date.new(2025, 10, 25))
          expect(submissions.size).to eq(2)
          expect(submissions).to contain_exactly(start_of_bst_day_submission, end_of_bst_day_submission)
        end

        it "returns submissions on the day of the clocks change" do
          submissions = described_class.on_day(Date.new(2025, 10, 26))
          expect(submissions.size).to eq(2)
          expect(submissions).to contain_exactly(start_of_change_day_submission, end_of_change_day_submission)
        end

        it "returns submissions on the day after the clocks change" do
          submissions = described_class.on_day(Date.new(2025, 10, 27))
          expect(submissions.size).to eq(2)
          expect(submissions).to contain_exactly(start_of_gmt_day_submission, end_of_gmt_day_submission)
        end
      end
    end

    describe ".in_week" do
      context "when the date is around the start of BST" do
        let!(:gmt_monday_submission) { create(:submission, created_at: Time.utc(2025, 3, 17, 0, 0, 0)) }
        let!(:gmt_sunday_submission) { create(:submission, created_at: Time.utc(2025, 3, 23, 23, 59, 59)) }

        let!(:clock_change_week_monday_submission) { create(:submission, created_at: Time.utc(2025, 3, 24, 0, 0, 0)) }
        let!(:clock_change_week_sunday_submission) { create(:submission, created_at: Time.utc(2025, 3, 30, 22, 59, 59)) }

        let!(:bst_monday_submission) { create(:submission, created_at: Time.utc(2025, 3, 30, 23, 0, 0)) }
        let!(:bst_sunday_submission) { create(:submission, created_at: Time.utc(2025, 4, 6, 22, 59, 59)) }

        it "returns the submissions for the week before the clocks change" do
          submissions = described_class.in_week(Time.utc(2025, 3, 17, 0, 0, 0))
          expect(submissions.size).to eq(2)
          expect(submissions).to contain_exactly(gmt_monday_submission, gmt_sunday_submission)
        end

        it "returns the submissions for the week of the clocks change" do
          submissions = described_class.in_week(Time.utc(2025, 3, 24, 0, 0, 0))
          expect(submissions.size).to eq(2)
          expect(submissions).to contain_exactly(clock_change_week_monday_submission, clock_change_week_sunday_submission)
        end

        it "returns the submissions for the week after the clocks change" do
          submissions = described_class.in_week(Time.utc(2025, 3, 30, 23, 0, 0))
          expect(submissions.size).to eq(2)
          expect(submissions).to contain_exactly(bst_monday_submission, bst_sunday_submission)
        end
      end

      context "when the date is around the end of BST" do
        let!(:bst_monday_submission) { create(:submission, created_at: Time.utc(2025, 10, 12, 23, 0, 0)) }
        let!(:bst_sunday_submission) { create(:submission, created_at: Time.utc(2025, 10, 19, 22, 59, 59)) }

        let!(:clock_change_week_monday_submission) { create(:submission, created_at: Time.utc(2025, 10, 19, 23, 0, 0)) }
        let!(:clock_change_week_sunday_submission) { create(:submission, created_at: Time.utc(2025, 10, 26, 23, 59, 59)) }

        let!(:gmt_monday_submission) { create(:submission, created_at: Time.utc(2025, 10, 27, 0, 0, 0)) }
        let!(:gmt_sunday_submission) { create(:submission, created_at: Time.utc(2025, 11, 2, 23, 59, 59)) }

        it "returns the submissions for the week before the clocks change" do
          submissions = described_class.in_week(Time.utc(2025, 10, 13, 23, 0, 0))
          expect(submissions.size).to eq(2)
          expect(submissions).to contain_exactly(bst_monday_submission, bst_sunday_submission)
        end

        it "returns the submissions for the week of the clocks change" do
          submissions = described_class.in_week(Time.utc(2025, 10, 20, 23, 0, 0))
          expect(submissions.size).to eq(2)
          expect(submissions).to contain_exactly(clock_change_week_monday_submission, clock_change_week_sunday_submission)
        end

        it "returns the submissions for the week after the clocks change" do
          submissions = described_class.in_week(Time.utc(2025, 10, 27, 0, 0, 0))
          expect(submissions.size).to eq(2)
          expect(submissions).to contain_exactly(gmt_monday_submission, gmt_sunday_submission)
        end
      end
    end

    describe ".without_immediate_delivery" do
      let!(:submission_without_deliveries) { create :submission }
      let!(:submission_with_batch_delivery_only) { create(:delivery, :daily_scheduled_delivery, submissions_count: 1).submissions.first }

      before do
        create(:delivery, :immediate)
        create(:delivery, :immediate, :failed)
      end

      it "returns submissions that have no immediate delivery" do
        expect(described_class.without_immediate_delivery).to contain_exactly(
          submission_without_deliveries,
          submission_with_batch_delivery_only,
        )
      end
    end

    describe ".ordered_by_form_version_and_date" do
      let(:first_form_version) { build :form_document, updated_at: Time.utc(2022, 6, 1, 12, 0, 0) }
      let(:second_form_version) { build :form_document, updated_at: Time.utc(2022, 12, 1, 12, 0, 0) }

      before do
        create :submission, form_document: second_form_version, created_at: Time.utc(2022, 12, 1, 21, 0, 0), reference: "fourth_submission"
        create :submission, form_document: first_form_version, created_at: Time.utc(2022, 12, 1, 15, 0, 0), reference: "third_submission"
        create :submission, form_document: second_form_version, created_at: Time.utc(2022, 12, 1, 13, 0, 0), reference: "second_submission"
        create :submission, form_document: first_form_version, created_at: Time.utc(2022, 12, 1, 9, 0, 0), reference: "first_submission"
      end

      it "returns the submissions in order" do
        expect(described_class.all.ordered_by_form_version_and_date.pluck(:reference)).to eq(%w[first_submission third_submission second_submission fourth_submission])
      end
    end
  end

  describe "#uploaded_file_keys" do
    it "returns the uploaded file keys from the stored answers" do
      submission = build :submission, answers: {
        "1" => { "uploaded_file_key" => "key1", "original_filename" => "a.png" },
        "2" => { "text" => "hello" },
        "3" => { "uploaded_file_key" => "", "original_filename" => "" },
        "4" => { "uploaded_file_key" => "key2", "original_filename" => "b.txt" },
      }

      expect(submission.uploaded_file_keys).to eq %w[key1 key2]
    end

    it "returns an empty array when there are no answers" do
      expect(build(:submission, answers: nil).uploaded_file_keys).to eq []
    end
  end

  describe "#journey" do
    let(:journey) { instance_double(Flow::Journey) }
    let(:english_form_with_version) { Api::V3::FormDocumentResource.new(name: "English form with a version") }
    let(:welsh_form_with_version) { Api::V3::FormDocumentResource.new(name: "Welsh form with a version") }

    before do
      allow(Flow::Journey).to receive(:new).and_return(journey)
    end

    context "when the submission has a form version" do
      let(:submission) do
        create(:submission,
               form_version: 1111,
               form_document: build(:form_document, name: "English form on submission"),
               welsh_form_document: build(:form_document, name: "Welsh form on submission"))
      end

      before do
        allow(Api::V3::FormDocumentRepository).to receive(:find_by_version).with(form_id: submission.form_id, version: 1111).and_return(english_form_with_version)
        allow(Api::V3::FormDocumentRepository).to receive(:find_by_version).with(form_id: submission.form_id, version: 1111, language: :cy).and_return(welsh_form_with_version)
      end

      it "builds the English journey from the English v3 form document" do
        expect(submission.journey).to eq(journey)
        expect(Flow::Journey).to have_received(:new).with(answer_store: anything, form_document: english_form_with_version)
      end

      it "builds the Welsh journey from the Welsh v3 form document" do
        expect(submission.journey(locale: :cy)).to eq(journey)
        expect(Flow::Journey).to have_received(:new).with(answer_store: anything, form_document: welsh_form_with_version)
      end
    end

    context "when the submission has no form version" do
      let(:submission) do
        create(:submission,
               form_document: build(:form_document, name: "English form on submission"),
               welsh_form_document: build(:form_document, name: "Welsh form on submission"))
      end

      it "builds the journeys from the form documents stored on the submission" do
        expect(Api::V3::FormDocumentRepository).not_to receive(:find_by_version)

        submission.journey
        submission.journey(locale: :cy)

        expect(Flow::Journey).to have_received(:new).with(answer_store: anything, form_document: have_attributes(name: "English form on submission"))
        expect(Flow::Journey).to have_received(:new).with(answer_store: anything, form_document: have_attributes(name: "Welsh form on submission"))
      end
    end
  end

  describe "#form" do
    context "when the submission has a form version" do
      let(:submission) { create(:submission, form_version: 1111, form_document: build(:form_document, name: "form on submission")) }
      let(:form_with_version) { Api::V3::FormDocumentResource.new(name: "form with a version") }

      before do
        allow(Api::V3::FormDocumentRepository).to receive(:find_by_version).and_return(form_with_version)
      end

      it "gets the form document from the v3 API" do
        expect(submission.form.name).to eq("form with a version")
        expect(Api::V3::FormDocumentRepository).to have_received(:find_by_version).with(form_id: submission.form_id, version: 1111)
      end

      it "raises an error when the form version cannot be found" do
        allow(Api::V3::FormDocumentRepository).to receive(:find_by_version).and_raise(ActiveRecord::RecordNotFound)

        expect { submission.form }.to raise_error(ActiveRecord::RecordNotFound)
      end
    end

    context "when the submission has no form version" do
      let(:submission) { create(:submission, form_document: build(:form_document, name: "form without version")) }

      it "gets the form document stored on the submission" do
        expect(Api::V3::FormDocumentRepository).not_to receive(:find_by_version)
        expect(submission.form.name).to eq("form without version")
      end
    end
  end

  describe "#form_name" do
    context "when the submission has a form version" do
      let(:submission) { create(:submission, form_version: 1111) }

      it "returns the name of the form from the v3 API" do
        allow(Api::V3::FormDocumentRepository).to receive(:find_by_version)
          .and_return(Api::V3::FormDocumentResource.new(name: "form with a version"))

        expect(submission.form_name).to eq("form with a version")
      end

      it "returns nil when the form has been deleted" do
        allow(Api::V3::FormDocumentRepository).to receive(:find_by_version)
          .and_raise(ActiveResource::ResourceNotFound.new(Struct.new(:code).new("404")))

        expect(submission.form_name).to be_nil
      end
    end

    context "when the submission has no form version" do
      let(:submission) { create(:submission, form_document: build(:form_document, name: "form without version")) }

      it "returns the name of the form stored on the submission" do
        expect(submission.form_name).to eq("form without version")
      end
    end
  end

  describe "#welsh_form" do
    context "when the submission has a form version" do
      let(:submission) do
        create(:submission,
               form_version: 1111,
               submission_locale: "cy",
               form_document: build(:form_document, name: "English form on submission"),
               welsh_form_document: build(:form_document, name: "Welsh form on submission"))
      end
      let(:welsh_form_with_version) { Api::V3::FormDocumentResource.new(name: "Welsh form with a version") }

      before do
        allow(Api::V3::FormDocumentRepository).to receive(:find_by_version).and_return(welsh_form_with_version)
      end

      it "gets the Welsh form document from the v3 API" do
        expect(submission.welsh_form.name).to eq("Welsh form with a version")
        expect(Api::V3::FormDocumentRepository).to have_received(:find_by_version).with(form_id: submission.form_id, version: 1111, language: :cy)
      end

      it "raises an error when the Welsh form version cannot be found" do
        allow(Api::V3::FormDocumentRepository).to receive(:find_by_version).and_raise(ActiveRecord::RecordNotFound)

        expect { submission.welsh_form }.to raise_error(ActiveRecord::RecordNotFound)
      end
    end

    context "when the submission has no form version" do
      let(:submission) do
        create(:submission,
               submission_locale: "cy",
               form_document: build(:form_document, name: "English form on submission"),
               welsh_form_document: build(:form_document, name: "Welsh form on submission"))
      end

      it "gets the Welsh form document stored on the submission" do
        expect(Api::V3::FormDocumentRepository).not_to receive(:find_by_version)
        expect(submission.welsh_form.name).to eq("Welsh form on submission")
      end
    end

    context "when the submission locale is not Welsh" do
      let(:submission) do
        create(:submission,
               form_version: 1111,
               submission_locale: "en",
               form_document: build(:form_document, name: "English form on submission"),
               welsh_form_document: build(:form_document, name: "Welsh form on submission"))
      end

      it "returns nil without fetching the Welsh form document" do
        expect(Api::V3::FormDocumentRepository).not_to receive(:find_by_version)
        expect(submission.welsh_form).to be_nil
      end
    end
  end

  describe "answer content methods" do
    subject(:submission) { create(:submission, form_document:, welsh_form_document:, answers:) }

    let(:form_document) do
      build(:form_document,
            steps: [
              build(:question_step, :with_text_settings, question_text: "What is your favourite colour?", id: "q1", next_step_id: "q2"),
              build(:question_step, :with_name_settings, question_text: "What is your name?", id: "q2"),
            ],
            start_page: "q1")
    end
    let(:welsh_form_document) do
      build(:form_document,
            steps: [
              build(:question_step, :with_text_settings, question_text: "Beth yw eich hoff liw?", id: "q1", next_step_id: "q2"),
              build(:question_step, :with_name_settings, question_text: "Beth yw dy enw?", id: "q2"),
            ],
            start_page: "q1")
    end
    let(:answers) { { "q1" => { text: "blue" }, "q2" => { first_name: "Jane", last_name: "Doe" } } }

    describe "#answer_content_for_email_markdown" do
      it "uses the English form document to construct the markdown by default" do
        result = submission.answer_content_for_email_markdown(heading_level: 4)

        expect(result).to include("What is your favourite colour?")
      end

      it "uses the Welsh form document to construct the markdown when the locale is :cy" do
        result = submission.answer_content_for_email_markdown(heading_level: 4, locale: :cy)

        expect(result).to include("Beth yw eich hoff liw?")
      end
    end
  end

  describe "#sent?" do
    context "when the submission is sent" do
      let(:submission) { create :submission, :sent }

      it "returns true" do
        expect(described_class).to be_sent(submission.reference)
      end
    end

    context "when the submission is not sent" do
      let(:submission) { create :submission, deliveries: [create(:delivery, :not_sent)] }

      it "returns false" do
        expect(described_class).not_to be_sent(submission.reference)
      end
    end

    context "when there is no submission" do
      it "returns false" do
        expect(described_class).not_to be_sent("999")
      end
    end

    context "when the submission has a webhook delivery" do
      it "returns false if the delivery is pending" do
        submission = create(:submission, deliveries: [create(:delivery, :pending, delivery_method: "webhook")])

        expect(described_class).not_to be_sent(submission.reference)
      end

      it "returns true if the delivery has been delivered" do
        submission = create(:submission, deliveries: [create(:delivery, :delivered, delivery_method: "webhook")])

        expect(described_class).to be_sent(submission.reference)
      end
    end

    context "when there are multiple deliveries for the submission" do
      it "returns false if any delivery is not sent" do
        submission = create(:submission, deliveries: [create(:delivery), create(:delivery, :not_sent)])

        expect(described_class).not_to be_sent(submission.reference)
      end

      it "returns true if all deliveries are sent" do
        submission = create(:submission, deliveries: [create(:delivery), create(:delivery)])
        expect(described_class).to be_sent(submission.reference)
      end
    end
  end

  describe "#submission_time" do
    subject(:submission) { described_class.create!(created_at: created_at) }

    context "with a time in BST" do
      let(:created_at) { Time.utc(2022, 9, 14, 7, 0, 0) }

      it "has BST timezone" do
        expect(submission.submission_time.zone).to eq("BST")
      end

      it "returns the local time when stringified" do
        expect(submission.submission_time.strftime("%-d %B %Y - %l:%M%P")).to eq("14 September 2022 -  8:00am")
      end
    end

    context "with a time in GMT" do
      let(:created_at) { Time.utc(2022, 12, 14, 13, 0, 0) }

      it "has GMT timezone" do
        expect(submission.submission_time.zone).to eq("GMT")
      end

      it "returns the local time when stringified" do
        expect(submission.submission_time.strftime("%-d %B %Y - %l:%M%P")).to eq("14 December 2022 -  1:00pm")
      end
    end
  end

  describe "#delivery_status" do
    subject(:submission) { create(:submission) }

    context "when all deliveries are delivered" do
      before do
        submission.deliveries.create!(delivery_schedule: :immediate, delivered_at: Time.zone.now)
        submission.deliveries.create!(delivery_schedule: :daily, delivered_at: Time.zone.now)
      end

      it "returns :delivered" do
        expect(submission.delivery_status).to eq(:delivered)
      end
    end

    context "when any delivery is pending and none are failed" do
      before do
        submission.deliveries.create!(delivery_schedule: :immediate, delivered_at: Time.zone.now)
        submission.deliveries.create!(delivery_schedule: :daily)
      end

      it "returns :pending" do
        expect(submission.delivery_status).to eq(:pending)
      end
    end

    context "when any delivery has failed" do
      before do
        submission.deliveries.create!(delivery_schedule: :immediate, delivered_at: Time.zone.now)
        submission.deliveries.create!(delivery_schedule: :daily, failed_at: Time.zone.now, failure_reason: "bounced")
      end

      it "returns :failed" do
        expect(submission.delivery_status).to eq(:failed)
      end
    end

    context "when there are both failed and pending deliveries" do
      before do
        submission.deliveries.create!(delivery_schedule: :immediate, failed_at: Time.zone.now, failure_reason: "bounced")
        submission.deliveries.create!(delivery_schedule: :daily)
      end

      it "returns :failed" do
        expect(submission.delivery_status).to eq(:failed)
      end
    end
  end

  describe "submission_locale" do
    subject(:submission) { create :submission }

    it "returns the submission locale" do
      expect(submission.submission_locale).to eq("en")
    end
  end

  describe "destroy" do
    subject(:submission) { create :submission }

    context "when there is a delivery only associated to this submission" do
      let!(:delivery) { submission.deliveries.create!(delivery_reference: "message-id") }

      it "destroys the SubmissionDelivery join record" do
        expect {
          submission.destroy
        }.to change(SubmissionDelivery, :count).by(-1)
      end

      it "destroys associated delivery record" do
        submission.destroy!
        expect(Delivery.exists?(delivery.id)).to be false
      end
    end

    context "when there is a delivery associated to multiple submissions" do
      let(:delivery) { create :delivery, delivery_reference: "message-id" }

      before do
        other_submission = create :submission
        SubmissionDelivery.create!(submission: submission, delivery: delivery)
        SubmissionDelivery.create!(submission: other_submission, delivery: delivery)
      end

      it "destroys the SubmissionDelivery join record" do
        expect {
          submission.destroy
        }.to change(SubmissionDelivery, :count).by(-1)
      end

      it "does not destroy associated delivery record" do
        submission.destroy!
        expect(Delivery.exists?(delivery.id)).to be true
      end
    end
  end
end
