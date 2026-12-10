class S3SubmissionService
  def initialize(submission:, delivery:)
    @submission = submission
    @delivery = delivery
    @journey = submission.journey
    @form = submission.form
    @file_upload_bucket_name = Settings.aws.file_upload_s3_bucket_name

    @s3_bucket_aws_account_id = @delivery.s3_bucket_aws_account_id.presence || @form.s3_bucket_aws_account_id
    @s3_bucket_name = @delivery.s3_bucket_name.presence || @form.s3_bucket_name
    @s3_bucket_region = @delivery.s3_bucket_region.presence || @form.s3_bucket_region
  end

  def submit
    raise StandardError, "S3 bucket name is not set" if @s3_bucket_name.blank?
    raise StandardError, "S3 bucket account ID is not set" if @s3_bucket_aws_account_id.blank?
    raise StandardError, "S3 bucket region is not set" if @s3_bucket_region.blank?

    # We send the uploaded files before the submissions CSV so that processors can have automations run when the CSV
    # file arrives and the referenced files will already be present
    copy_uploaded_files_to_bucket

    submission_content, key =
      case @delivery.formats
      when %w[csv]
        [generate_csv_submission, generate_key("form_submission.csv")]
      when %w[json]
        [generate_json_submission, generate_key("form_submission.json")]
      else
        raise StandardError, "Unsupported submission format: #{@delivery.formats.inspect}"
      end

    upload_submission_to_s3(submission_content, key)

    key
  end

private

  def generate_csv_submission
    CsvGenerator.generate_submission(
      submission: @submission,
      is_s3_submission: true,
    )
  end

  def generate_json_submission
    JsonSubmissionGenerator.generate_submission(
      submission: @submission,
      is_s3_submission: true,
    )
  end

  def copy_uploaded_files_to_bucket
    @journey.completed_file_upload_questions.each(&method(:copy_file_to_bucket))
  end

  def copy_file_to_bucket(file)
    source_key = file.uploaded_file_key
    target_key = uploaded_file_target_key(file)
    s3_client.copy_object({
      bucket: @s3_bucket_name,
      expected_bucket_owner: @s3_bucket_aws_account_id,
      copy_source: "/#{@file_upload_bucket_name}/#{source_key}",
      key: target_key,
      tagging_directive: "REPLACE", # we don't want to copy tags
    })
    Rails.logger.info("Copied uploaded file to submission S3 bucket", {
      source_key:,
      target_key:,
    })
  end

  def upload_submission_to_s3(submission_content, key)
    s3_client.put_object({
      body: submission_content,
      bucket: @s3_bucket_name,
      expected_bucket_owner: @s3_bucket_aws_account_id,
      key: key,
    })
    Rails.logger.info("Uploaded submission to S3", { key: })

    submission_duration_ms = (Time.current - @submission.submission_time).in_milliseconds.round
    CloudWatchService.record_submission_delivery_latency_metric(submission_duration_ms, "S3")
  end

  def s3_client
    @s3_client ||= Aws::S3::Client.new(
      region: @s3_bucket_region,
      credentials: assume_role,
    )
  end

  def assume_role
    role_session_name = "forms-runner-#{@submission.reference}"
    credentials = Aws::AssumeRoleCredentials.new(
      client: Aws::STS::Client.new,
      role_arn: Settings.aws.s3_submission_iam_role_arn,
      role_session_name:,
    )
    Rails.logger.info "Assumed S3 role", { role_session_name: }
    credentials
  end

  def uploaded_file_target_key(file)
    generate_key(file.filename_for_s3_submission)
  end

  def generate_key(filename)
    folder = @submission.preview? ? "test_form_submissions" : "form_submissions"
    formatted_timestamp = @submission.submission_time.utc.strftime("%Y%m%dT%H%M%SZ")
    "#{folder}/#{@form.id}/#{formatted_timestamp}_#{@submission.reference}/#{filename}"
  end
end
