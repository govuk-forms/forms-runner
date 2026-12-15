class Submission < ApplicationRecord
  include HasUploadedFileKeys

  has_many :submission_deliveries, dependent: :destroy
  has_many :deliveries, through: :submission_deliveries

  scope :for_form_and_mode, lambda { |form_id, mode|
    where(form_id: form_id, mode: mode)
  }

  scope :on_day, lambda { |date|
    range = date.in_time_zone(TimeZoneUtils.submission_time_zone).all_day
    where(created_at: range)
  }

  scope :in_week, lambda { |time_in_week|
    range = time_in_week.in_time_zone(TimeZoneUtils.submission_time_zone).all_week(:monday)
    where(created_at: range)
  }

  # Uses NOT EXISTS rather than NOT IN, because once the subquery is too big to hash in memory, Postgres checks NOT IN
  # by scanning the whole subquery for every submission
  scope :without_immediate_delivery, lambda {
    where.not(
      Delivery.immediate.joins(:submission_deliveries)
        .where("submission_deliveries.submission_id = submissions.id")
        .arel.exists,
    )
  }

  scope :ordered_by_form_version_and_date, lambda {
    order(Arel.sql("(form_document->>'updated_at')::timestamptz ASC, created_at ASC"))
  }

  delegate :preview?, to: :mode_object

  encrypts :answers

  def journey(locale: :en)
    return welsh_journey if locale.to_sym == :cy

    english_journey
  end

  def form
    @form ||= Form.new(form_document_resource)
  end

  def form_name
    form.name
  rescue ActiveResource::ResourceNotFound
    nil
  end

  def welsh_form
    @welsh_form ||= Form.new(welsh_form_document_resource) if submission_locale == "cy"
  end

  def submission_time
    created_at.in_time_zone(TimeZoneUtils.submission_time_zone)
  end

  def payment_url
    form.payment_url_with_reference(reference)
  end

  def delivery_status
    delivery_statuses = deliveries.map(&:status)

    return :failed if delivery_statuses.include?(:failed)
    return :pending if delivery_statuses.include?(:pending)

    :delivered
  end

  # @deprecated
  # TODO: update e2e tests so we don't need the API that uses this method - https://trello.com/c/9JqCJUCZ
  def self.sent?(reference)
    submission = Submission.find_by(reference: reference)
    # Webhook deliveries are given their delivery reference before they're sent
    submission&.deliveries&.immediate&.all? { |d| d.webhook? ? d.delivered? : d.delivery_reference.present? }
  end

  def mode_object
    Mode.new(mode)
  end

  def answer_content_for_email_markdown(heading_level:, locale: :en, confirmation_email: false)
    ses_email_formatter(locale, confirmation_email).build_question_answers_section_markdown(heading_level:)
  end

private

  def answer_store
    Store::DatabaseAnswerStore.new(answers)
  end

  def ses_email_formatter(locale, confirmation_email)
    SesEmailFormatter.new(submission_reference: reference, steps: journey(locale:).completed_steps,
                          confirmation_email:)
  end

  def english_journey
    @english_journey ||= Flow::Journey.new(answer_store:, form_document: form_document_resource)
  end

  def welsh_journey
    @welsh_journey ||= Flow::Journey.new(answer_store:, form_document: welsh_form_document_resource)
  end

  def form_document_resource
    @form_document_resource ||=
      if form_version.present?
        Api::V3::FormDocumentRepository.find_by_version(form_id:, version: form_version)
      else
        # we can delete this fallback once we have migrated all submissions to include the form version (after 1 Nov 26)
        Api::V2::FormDocumentResource.new(form_document, true)
      end
  end

  def welsh_form_document_resource
    @welsh_form_document_resource ||=
      if form_version.present?
        Api::V3::FormDocumentRepository.find_by_version(form_id:, version: form_version, language: :cy)
      else
        # we can delete this fallback once we have migrated all submissions to include the form version (after 1 Nov 26)
        Api::V2::FormDocumentResource.new(welsh_form_document, true)
      end
  end
end
