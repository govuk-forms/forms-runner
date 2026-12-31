namespace :submissions do
  desc "Check delivery statuses"
  task check_delivery_statuses: :environment do
    Rails.logger.info "#{Delivery.pending.count} pending deliveries"
    Rails.logger.info "#{Delivery.failed.count} failed deliveries"
  end

  desc "List all failed submission deliveries for the given form ID"
  task :list_failed_submissions_for_form, %i[form_id] => :environment do |_t, args|
    form_id = args[:form_id]

    usage_message = "usage: rake submissions:list_failed_submissions_for_form[<form_id>]".freeze
    abort usage_message if form_id.blank?

    deliveries = Delivery.failed.joins(:submissions).where(submissions: { form_id: form_id }).distinct
    Rails.logger.info "Found #{deliveries.length} failed submission deliveries for form with ID #{form_id}"
    deliveries.immediate.each do |delivery|
      submission = delivery.submissions.first
      Rails.logger.info "Immediate delivery - delivery method: #{delivery.delivery_method}, submission reference: #{submission.reference}, created_at: #{submission.created_at}, last_attempt_at: #{delivery.last_attempt_at}"
    end
    deliveries.daily.each do |delivery|
      Rails.logger.info "Daily batch delivery - delivery_reference: #{delivery.delivery_reference}, created_at: #{delivery.created_at}, last_attempt_at: #{delivery.last_attempt_at}"
    end
    deliveries.weekly.each do |delivery|
      Rails.logger.info "Weekly batch delivery - delivery_reference: #{delivery.delivery_reference}, created_at: #{delivery.created_at}, last_attempt_at: #{delivery.last_attempt_at}"
    end
  end

  # Print attributes for a submission
  #
  # Given just a submission reference, it prints the whole submission record, with the answers filtered out.
  # If you need to see the actual answer data, provide one or more step_ids as well.
  #
  # Example:
  #
  #   submissions:inspect_submission_data[S37296TN]
  #   submissions:inspect_submission_data[S37296TN,Y5YQWF2w,SfPkwVkM]
  #
  desc "Fetch and display data for a specific submission given a reference"
  task :inspect_submission_data, [:reference] => :environment do |_t, args|
    reference, *step_ids = args.to_a

    submission = Submission.find_by(reference: reference)
    abort "Submission with reference #{reference} not found" if submission.nil?

    if step_ids.empty?
      puts "Data for submission with reference #{reference}:"
      pp submission
    else
      step_ids.each do |step_id|
        question_text = submission.journey.step_by_id(step_id).question_text
        puts "Answer(s) to #{step_id} (#{question_text}) for submission with reference #{reference}"
        pp submission.answers.slice(step_id)
      end
    end
  end

  # Print the deliveries for a submission, along with any reasons they failed
  #
  # For each delivery it prints the delivery status and timestamps, the SES bounce details if the email bounced, and
  # the error for any failed delivery job.
  #
  # Example:
  #
  #   submissions:inspect_submission_deliveries[S37296TN]
  #
  desc "Show the delivery status and any failure details for a submission given a reference"
  task :inspect_submission_deliveries, %i[reference] => :environment do |_, args|
    reference = args[:reference]

    usage_message = "usage: rake submissions:inspect_submission_deliveries[<reference>]".freeze
    abort usage_message if reference.blank?

    submission = Submission.find_by(reference: reference)
    abort "Submission with reference #{reference} not found" if submission.nil?

    deliveries = submission.deliveries.order(:created_at)

    puts "Submission #{reference} for form #{submission.form_id} (#{submission.mode}) created at #{submission.created_at}"
    puts "Found #{deliveries.length} deliveries"

    deliveries.each do |delivery|
      puts ""
      print_delivery_details(delivery)

      solid_queue_jobs_for_delivery(delivery).joins(:failed_execution).includes(:failed_execution).find_each do |job|
        print_failed_delivery_job(job)
      end
    end
  end

  # Lists the immediate deliveries counted by the form.submission.delivery.oldest_undelivered.age metric, to help work
  # out why they haven't been delivered.
  #
  # It prints a summary of why the deliveries are undelivered and which forms they are for, followed by the details of
  # the oldest deliveries, including their timestamps, any failure details and any delivery jobs for them.
  #
  # The mode and delivery method arguments match the attributes of the metric. They default to "form" and "email", and
  # the number of oldest deliveries to show defaults to 10.
  #
  # Pending deliveries for submissions created in the last 30 minutes are left out, as they are probably still being
  # sent or waiting for SES to confirm they were delivered. Set min_age_minutes to change this, or to 0 to include
  # them. Failed deliveries are always included, however recent.
  #
  # Example:
  #
  #   submissions:list_undelivered_deliveries
  #   submissions:list_undelivered_deliveries[form,email,20]
  #   submissions:list_undelivered_deliveries[form,email,20,0]
  #
  desc "List undelivered immediate deliveries, as counted by the oldest undelivered delivery age metric"
  task :list_undelivered_deliveries, %i[mode delivery_method limit min_age_minutes] => :environment do |_, args|
    mode = args[:mode].presence || "form"
    delivery_method = args[:delivery_method].presence || "email"
    limit = Integer(args[:limit].presence || 10, exception: false)
    min_age_minutes = Integer(args[:min_age_minutes].presence || "30", 10, exception: false)

    usage_message = "usage: rake submissions:list_undelivered_deliveries[<mode>,<delivery_method>,<limit>,<min_age_minutes>]".freeze
    valid_args = mode.in?(DeliveryMetricsJob::MODES) &&
      delivery_method.in?(Delivery.delivery_methods.values) &&
      limit&.positive? &&
      min_age_minutes.present? && !min_age_minutes.negative?
    abort usage_message unless valid_args

    # This matches the query DeliveryMetricsJob uses to record the metric
    all_undelivered = Delivery.immediate.undelivered
                              .joins(:submissions)
                              .where(submissions: { mode: }, delivery_method:)

    recent_pending = all_undelivered.pending.where(submissions: { created_at: min_age_minutes.minutes.ago.. })
    undelivered = all_undelivered.where.not(id: recent_pending.select(:id))

    total = undelivered.count
    puts "#{total} undelivered immediate #{delivery_method} deliveries for submissions with mode #{mode}"

    recent_pending_count = recent_pending.count
    if recent_pending_count.positive?
      puts "Not including #{recent_pending_count} pending deliveries for submissions created in the last #{min_age_minutes} minutes, which may still be delivered"
    end

    next if total.zero?

    puts ""
    puts "By reason:"
    undelivered.map { |delivery| undelivered_delivery_summary_reason(delivery) }
               .tally
               .sort_by { |_, count| -count }
               .each { |reason, count| puts "  #{reason}: #{count}" }

    puts ""
    puts "By form (top 10):"
    undelivered.group("submissions.form_id")
               .count
               .sort_by { |_, count| -count }
               .first(10)
               .each { |form_id, count| puts "  form #{form_id}: #{count}" }

    oldest_deliveries = undelivered.preload(:submissions).order("submissions.created_at").limit(limit)

    puts ""
    puts "Oldest #{oldest_deliveries.length}:"

    oldest_deliveries.each do |delivery|
      submission = delivery.submissions.first
      jobs = solid_queue_jobs_for_delivery(delivery).order(:created_at).to_a

      puts ""
      puts "Submission #{submission.reference} for form #{submission.form_id} (#{safe_form_name(submission) || 'unknown form name'}) created at #{submission.created_at}, #{age_in_words(submission.created_at)} ago"
      print_delivery_details(delivery, indent: "  ")

      puts "    no delivery jobs found, finished jobs are cleared from the queue database" if jobs.empty?
      jobs.each do |job|
        if job.failed?
          print_failed_delivery_job(job, indent: "  ")
        else
          puts "    job: #{job.active_job_id} (#{job.class_name}) #{job.status || 'unknown status'}, created at #{job.created_at}#{", scheduled at #{job.scheduled_at}" if job.scheduled_at.present?}"
        end
      end
    end
  end

  desc "Retry failed deliveries"
  task :retry_failed_deliveries, %i[form_id] => :environment do |_, args|
    form_id = args[:form_id]

    usage_message = "usage: rake submissions:retry_failed_deliveries[<form_id>]".freeze
    abort usage_message if form_id.blank?

    failed_deliveries = Delivery.failed.joins(:submissions).where(submissions: { form_id: form_id }).distinct

    Rails.logger.info "#{failed_deliveries.length} deliveries to retry for form with ID: #{form_id}"

    failed_deliveries.each do |delivery|
      if delivery.immediate?
        submission = delivery.submissions.first
        Rails.logger.info "Retrying delivery with delivery_id: #{delivery.id} for submission with reference #{submission.reference} for form with ID: #{form_id}"
        immediate_delivery_job_class(delivery).perform_later(delivery)
      elsif delivery.daily?
        Rails.logger.info "Retrying daily batch delivery with delivery_id: #{delivery.id} for date: #{delivery.batch_begin_at.to_date} for form with ID: #{form_id}"
        SendSubmissionBatchJob.perform_later(delivery:)
      elsif delivery.weekly?
        Rails.logger.info "Retrying weekly batch delivery with delivery_id: #{delivery.id} for week starting: #{delivery.batch_begin_at.to_date} for form with ID: #{form_id}"
        SendSubmissionBatchJob.perform_later(delivery:)
      end
    end
  end

  # Retry a single immediate delivery, whether it's an email, an upload to S3 or a webhook request
  #
  # The delivery is sent again whatever its current status, so check whether it has already been received first. The
  # delivery ID is shown by submissions:inspect_submission_deliveries, it isn't the same as the delivery reference.
  #
  # Set dry_run to true to log the delivery that would be retried without sending it.
  #
  # Example:
  #
  #   submissions:retry_delivery[1234,true]
  #
  desc "Retry a single immediate delivery given a delivery ID"
  task :retry_delivery, %i[delivery_id dry_run] => :environment do |_, args|
    # Don't rely on Active Record to cast the ID, as it would use any leading digits of a delivery reference as the ID.
    # Specify base 10, as otherwise an ID with a leading zero would be treated as octal.
    delivery_id = Integer(args[:delivery_id], 10, exception: false)
    dry_run_arg = args[:dry_run]
    dry_run = dry_run_arg == "true"

    usage_message = "usage: rake submissions:retry_delivery[<delivery_id>,<dry_run>]".freeze
    abort usage_message unless delivery_id&.positive? && dry_run_arg.in?(%w[true false])

    log_dry_run(dry_run)

    delivery = Delivery.find_by(id: delivery_id)
    abort "Delivery with ID #{delivery_id} not found" if delivery.nil?
    abort "Delivery with ID #{delivery_id} is a #{delivery.delivery_schedule} delivery, only immediate deliveries can be retried" unless delivery.immediate?

    submission = delivery.submissions.sole
    delivery_description = "#{delivery.delivery_method} delivery with delivery_id: #{delivery.id} and status: #{delivery.status} for submission with reference #{submission.reference} for form with ID: #{submission.form_id}"

    if dry_run
      Rails.logger.info "Would retry #{delivery_description}"
    else
      Rails.logger.info "Retrying #{delivery_description}"
      immediate_delivery_job_class(delivery).perform_later(delivery)
    end
  end

  desc "Retry a single immediate delivery, using the latest delivery configuration"
  task :redo_delivery, %i[delivery_id dry_run] => :environment do |_, args|
    delivery_id = Integer(args[:delivery_id], 10, exception: false)
    dry_run_arg = args[:dry_run]
    dry_run = args[:dry_run] == "true"

    usage_message = "usage: rake submissions:redo_delivery[<delivery_id>, <dry_run>]".freeze
    abort usage_message unless delivery_id&.positive? && dry_run_arg.in?(%w[true false])

    log_dry_run(dry_run)

    delivery = Delivery.find_by(id: delivery_id)
    abort "Delivery with ID #{delivery_id} not found" if delivery.nil?

    # immediate deliveries will have only one submission
    # batch deliveries can have multiple submissions but all will have the same form and mode
    submission = delivery.submissions.first
    mode = Mode.new(submission.mode)
    form_id = submission.form_id

    delivery_configurations = Api::DeliveryConfigurationResource.from_form(form_id, draft: mode.preview_draft?)
    delivery_configuration = delivery_configurations.filter { |c| c.delivery_schedule == delivery.delivery_schedule && c.delivery_method == delivery.delivery_method }.sole

    Rails.logger.info <<~LOG
      Found delivery #{delivery.id}:
      Delivery #{delivery.id} #{delivery.delivery_schedule} #{delivery.delivery_method} #{delivery.status}
        Form #{form_id}
        Submission mode: #{mode}
        Submissions:
      #{delivery.submissions.map { "  - #{submission.reference}" }.join("\n")}
    LOG

    configuration_description = "current #{mode} delivery configuration"

    if dry_run
      Rails.logger.info "Would retry delivery #{delivery.id} with #{configuration_description}"
    else
      Rails.logger.info "Retrying delivery #{delivery.id} with #{configuration_description}"
      method_attrs = case delivery_configuration.delivery_method.to_sym
                     when :email
                       {
                         submission_email: delivery_configuration.submission_email,
                       }
                     when :s3
                       {
                         s3_bucket_name: delivery_configuration.s3_bucket_name,
                         s3_bucket_aws_account_id: delivery_configuration.s3_bucket_aws_account_id,
                         s3_bucket_region: delivery_configuration.s3_bucket_region,
                       }
                     when :webhook
                       {
                         webhook_url: delivery_configuration.webhook_url,
                         webhook_endpoint_id: delivery_configuration.webhook_endpoint_id,
                         webhook_signing_secret_version: delivery_configuration.webhook_signing_secret_version,
                       }
                     else
                       raise "Don't know how to handle delivery method: #{delivery_configuration.delivery_method}"
                     end

      delivery.update!(
        formats: delivery_configuration.formats,
        **method_attrs,
      )

      if delivery.immediate?
        immediate_delivery_job_class(delivery).perform_later(delivery)
      else
        SendSubmissionBatchJob.perform_later(delivery:)
      end
    end
  end

  # Delete a single immediate delivery that will never be delivered, for example because an uploaded file is missing
  # from S3, so that it is no longer counted by the form.submission.delivery.oldest_undelivered.age metric.
  #
  # The submission must have another immediate delivery, as otherwise it would be counted by the
  # form.submission.without_immediate_delivery.count metric instead. If it doesn't, delete the submission. Deliveries
  # that have been delivered can't be deleted.
  #
  # The delivery can't be recovered once deleted, so its details are logged first. Set dry_run to true to log the
  # delivery that would be deleted without deleting it.
  #
  # Example:
  #
  #   submissions:delete_delivery[1234,true]
  #
  desc "Delete a single undelivered immediate delivery given a delivery ID"
  task :delete_delivery, %i[delivery_id dry_run] => :environment do |_, args|
    # Don't rely on Active Record to cast the ID, as it would use any leading digits of a delivery reference as the ID.
    # Specify base 10, as otherwise an ID with a leading zero would be treated as octal.
    delivery_id = Integer(args[:delivery_id], 10, exception: false)
    dry_run_arg = args[:dry_run]
    dry_run = dry_run_arg == "true"

    usage_message = "usage: rake submissions:delete_delivery[<delivery_id>,<dry_run>]".freeze
    abort usage_message unless delivery_id&.positive? && dry_run_arg.in?(%w[true false])

    log_dry_run(dry_run)

    delivery = Delivery.find_by(id: delivery_id)
    abort "Delivery with ID #{delivery_id} not found" if delivery.nil?
    abort "Delivery with ID #{delivery_id} is a #{delivery.delivery_schedule} delivery, only immediate deliveries can be deleted" unless delivery.immediate?
    abort "Delivery with ID #{delivery_id} has been delivered, only undelivered deliveries can be deleted" if delivery.delivered?

    submission = delivery.submissions.sole
    unless submission.deliveries.immediate.where.not(id: delivery.id).exists?
      abort "Delivery with ID #{delivery_id} is the only immediate delivery for submission with reference #{submission.reference}, delete the submission instead"
    end

    delivery_description = "#{delivery.delivery_method} delivery with delivery_id: #{delivery.id}, status: #{delivery.status}, " \
                           "failure_reason: #{delivery.failure_reason.presence || 'none'}, created_at: #{delivery.created_at} " \
                           "for submission with reference #{submission.reference} for form with ID: #{submission.form_id}"

    if dry_run
      Rails.logger.info "Would delete #{delivery_description}"
    else
      delivery.destroy!
      Rails.logger.info "Deleted #{delivery_description}"
    end
  end

  desc "Disregard bounced delivery"
  task :disregard_bounced_delivery, %i[delivery_reference] => :environment do |_, args|
    delivery_reference = args[:delivery_reference]

    usage_message = "usage: rake submissions:disregard_bounced_delivery[<delivery_reference>]".freeze
    abort usage_message if delivery_reference.blank?

    delivery = Delivery.find_by(delivery_reference: delivery_reference)

    if delivery.blank?
      Rails.logger.info "No delivery found with delivery_reference #{delivery_reference}"
      next
    end

    unless delivery.failed?
      Rails.logger.info "Delivery with delivery_reference #{delivery_reference} hasn't bounced"
      next
    end

    delivery.update!(failed_at: nil, failure_reason: nil)
    Rails.logger.info "Disregarded bounce of delivery with delivery_reference #{delivery_reference}"
  end

  desc "Disregard bounced deliveries created between two timestamps for a specific form"
  task :disregard_bounced_deliveries_for_form, %i[form_id start_timestamp end_timestamp dry_run] => :environment do |_, args|
    form_id = args[:form_id]
    start_timestamp = args[:start_timestamp]
    end_timestamp = args[:end_timestamp]
    dry_run_arg = args[:dry_run]
    dry_run = dry_run_arg == "true"

    usage_message = "usage: rake submissions:disregard_bounced_deliveries_for_form[<form_id>, <start_timestamp>, <end_timestamp>, <dry_run>]".freeze
    if form_id.blank? || start_timestamp.blank? || end_timestamp.blank? || !dry_run_arg.in?(%w[true false])
      abort usage_message
    end

    start_time = Time.zone.parse(start_timestamp)
    end_time = Time.zone.parse(end_timestamp)

    if start_time.nil? || end_time.nil?
      abort "Error: Invalid timestamp format. Use ISO 8601 format (e.g. '2024-01-01T00:00:00Z')"
    end

    if start_time >= end_time
      abort "Error: Start timestamp must be before end timestamp"
    end

    log_dry_run(dry_run)

    deliveries = Delivery.failed
                         .joins(:submissions)
                         .where(submissions: { form_id: form_id })
                         .where(created_at: start_time..end_time)
                         .distinct

    Rails.logger.info "Found #{deliveries.length} bounced submission deliveries to disregard for form ID #{form_id} in time range: #{start_time} to #{end_time}"

    deliveries.each do |delivery|
      if dry_run
        Rails.logger.info "Would disregard bounce of delivery with delivery_reference #{delivery.delivery_reference} which was created at #{delivery.created_at}"
      else
        delivery.update!(failed_at: nil, failure_reason: nil)
        Rails.logger.info "Disregarded bounce of delivery with delivery_reference #{delivery.delivery_reference}"
      end
    end
  end

  desc "Re-deliver submissions created between two timestamps for a specific form"
  task :redeliver_submissions_by_date, %i[form_id start_timestamp end_timestamp dry_run] => :environment do |_, args|
    form_id = args[:form_id]
    start_timestamp = args[:start_timestamp]
    end_timestamp = args[:end_timestamp]
    dry_run_arg = args[:dry_run]
    dry_run = dry_run_arg == "true"

    usage_message = "usage: rake submissions:redeliver_submissions_by_date[<form_id>,<start_timestamp>,<end_timestamp>,<dry_run>]".freeze

    if form_id.blank? || start_timestamp.blank? || end_timestamp.blank? || !dry_run_arg.in?(%w[true false])
      abort usage_message
    end

    start_time = Time.zone.parse(start_timestamp)
    end_time = Time.zone.parse(end_timestamp)

    if start_time.nil? || end_time.nil?
      abort "Error: Invalid timestamp format. Use ISO 8601 format (e.g. '2024-01-01T00:00:00Z')"
    end

    if start_time >= end_time
      abort "Error: Start timestamp must be before end timestamp"
    end

    submissions_to_redeliver = Submission.where(form_id: form_id)
                                         .where(created_at: start_time..end_time)

    Rails.logger.info "Time range: #{start_time} to #{end_time}"
    log_dry_run(dry_run)

    if submissions_to_redeliver.any?
      Rails.logger.info "Found #{submissions_to_redeliver.count} submissions to re-deliver for form ID: #{form_id}"

      submissions_to_redeliver.each do |submission|
        if dry_run
          Rails.logger.info "Would re-deliver submission with reference #{submission.reference}"
        else
          Rails.logger.info "Re-delivering submission email for submission with reference #{submission.reference}"
          submission.deliveries.immediate.email.each do |delivery|
            SendSubmissionJob.perform_later(delivery)
          end
        end
      end
    else
      Rails.logger.info "No submissions found matching the criteria"
    end
  end

  desc "Re-deliver submission batch deliveries created between two timestamps for a specific form"
  task :redeliver_batches_by_date, %i[form_id start_timestamp end_timestamp dry_run] => :environment do |_, args|
    form_id = args[:form_id]
    start_timestamp = args[:start_timestamp]
    end_timestamp = args[:end_timestamp]
    dry_run_arg = args[:dry_run]
    dry_run = dry_run_arg == "true"

    usage_message = "usage: rake submissions:redeliver_batches_by_date[<form_id>,<start_timestamp>,<end_timestamp>,<dry_run>]".freeze

    if form_id.blank? || start_timestamp.blank? || end_timestamp.blank? || !dry_run_arg.in?(%w[true false])
      abort usage_message
    end

    start_time = Time.zone.parse(start_timestamp)
    end_time = Time.zone.parse(end_timestamp)

    if start_time.nil? || end_time.nil?
      abort "Error: Invalid timestamp format. Use ISO 8601 format (e.g. '2024-01-01T00:00:00Z')"
    end

    if start_time >= end_time
      abort "Error: Start timestamp must be before end timestamp"
    end

    deliveries_to_redeliver = Delivery.joins(:submissions)
                                      .where(submissions: { form_id: form_id })
                                      .where.not(delivery_schedule: "immediate")
                                      .where(created_at: start_time..end_time)
                                      .distinct

    Rails.logger.info "Time range: #{start_time} to #{end_time}"
    log_dry_run(dry_run)

    if deliveries_to_redeliver.any?
      Rails.logger.info "Found #{deliveries_to_redeliver.count} submission batches to re-deliver for form ID: #{form_id}"

      deliveries_to_redeliver.each do |delivery|
        if dry_run
          Rails.logger.info "Would re-deliver batch with ID #{delivery.id} and delivery reference #{delivery.delivery_reference}"
        else
          Rails.logger.info "Re-delivering batch ID #{delivery.id} and delivery reference #{delivery.delivery_reference}"
          SendSubmissionBatchJob.perform_later(delivery:)
        end
      end
    else
      Rails.logger.info "No batches found matching the criteria"
    end
  end

  namespace :file_answers do
    desc "Generate filename for file upload answers that do not have an original filename stored and schedule the submission to be sent"
    task :fix_missing_original_filenames, %i[reference] => :environment do |_, args|
      submission = Submission.find_by(reference: args.reference)
      abort "No submission found with reference #{args.reference}" if submission.blank?

      submission.answers.each_pair do |question_id, answer|
        next unless answer.include?("original_filename") && answer["original_filename"].blank? && answer["uploaded_file_key"].present?

        Rails.logger.info "Updating blank original_filename for answer to question #{question_id} in submission with reference #{submission.reference}"

        step = submission.journey.step_by_id(question_id)
        extension = ::File.extname(answer["uploaded_file_key"])
        filename = "#{step.step_number}-#{step.question_text.parameterize}#{extension}"
        answer["original_filename"] = filename
      end

      submission.save!

      if submission.answers_previously_changed?
        Rails.logger.info "Submission for reference #{submission.reference} has been updated, retry submission with jobs:retry_failed"
      else
        Rails.logger.info "No filenames missing, nothing to do"
      end
    end
  end
end

def immediate_delivery_job_class(delivery)
  if delivery.s3?
    SendS3SubmissionJob
  elsif delivery.webhook?
    SendWebhookSubmissionJob
  else
    SendSubmissionJob
  end
end

def print_delivery_details(delivery, indent: "")
  puts "#{indent}Delivery #{delivery.id} (#{delivery.delivery_method}, #{delivery.delivery_schedule})"
  puts "#{indent}  status: #{delivery.status}"
  puts "#{indent}  delivery_reference: #{delivery.delivery_reference.presence || missing_delivery_reference_description(delivery)}"
  %i[submission_email s3_bucket_aws_account_id s3_bucket_name s3_bucket_region webhook_url batch_begin_at created_at last_attempt_at delivered_at failed_at failure_reason].each do |attribute|
    value = delivery.public_send(attribute)
    puts "#{indent}  #{attribute}: #{value}" if value.present?
  end

  if delivery.failure_reason == "bounced" && delivery.failure_details.present?
    bounce = delivery.failure_details
    puts "#{indent}  bounce: #{bounce['bounceType']}/#{bounce['bounceSubType']} at #{bounce['timestamp']}"
    Array(bounce["bouncedRecipients"]).each do |recipient|
      puts "#{indent}  bounced recipient: #{recipient['emailAddress']}, action: #{recipient['action']}, status: #{recipient['status']}, diagnostic code: #{recipient['diagnosticCode']}"
    end
  end
end

def missing_delivery_reference_description(delivery)
  case delivery.delivery_method
  when "s3"
    "(none, the file has not yet been uploaded to S3)"
  else
    "(none, the email has not yet been sent by SES)"
  end
end

def print_failed_delivery_job(job, indent: "")
  failed_execution = job.failed_execution
  puts "#{indent}  failed job: #{job.active_job_id} (#{job.class_name}) failed at #{failed_execution.created_at}"
  puts "#{indent}    error: #{failed_execution.exception_class}: #{failed_execution.message.to_s.truncate(500)}"
end

def solid_queue_jobs_for_delivery(delivery)
  # Solid Queue is in a separate database, so match on the delivery's GlobalID in the serialized job arguments
  delivery_global_id = delivery.to_global_id.to_s
  SolidQueue::Job.where("arguments LIKE ?", "%\"#{SolidQueue::Job.sanitize_sql_like(delivery_global_id)}\"%")
end

# A reason that can be worked out without looking up the delivery's jobs, so it can be used for every undelivered
# delivery
def undelivered_delivery_summary_reason(delivery)
  return "bounced" if delivery.failed? && delivery.failure_reason == "bounced"
  return "failed (#{delivery.failure_reason})" if delivery.failed?
  # Webhook deliveries are given their delivery reference before they're sent
  return "sent, but not confirmed as delivered" if delivery.delivery_reference.present? && !delivery.webhook?
  # Webhook jobs keep retrying failed requests until they run out of attempts, then mark the delivery as failed
  return "retrying" if delivery.webhook? && delivery.last_attempt_at.present?

  "not sent"
end

def safe_form_name(submission)
  submission.form_name
rescue StandardError
  nil
end

def age_in_words(time)
  total_minutes = ((Time.current - time) / 60).to_i
  days, remaining_minutes = total_minutes.divmod(24 * 60)
  hours, minutes = remaining_minutes.divmod(60)
  "#{days}d #{hours}h #{minutes}m"
end

def log_dry_run(dry_run)
  Rails.logger.info "Dry run mode: #{dry_run ? 'enabled' : 'disabled'}"
end
