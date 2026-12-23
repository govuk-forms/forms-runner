FactoryBot.define do
  factory :delivery do
    delivery_reference { Faker::Alphanumeric.alphanumeric }
    created_at { Time.current }
    delivery_schedule { :immediate }
    last_attempt_at { Time.current + 10.seconds }
    delivery_method { "email" }
    formats { [] }

    trait :email do
      delivery_method { "email" }
      submission_email { Faker::Internet.email domain: "example.gov.uk" }
    end

    trait :s3 do
      formats { %w[csv] }

      delivery_method { "s3" }
      s3_bucket_aws_account_id { Faker::Bank.account_number }
      s3_bucket_name { Faker::Internet.slug }
      s3_bucket_region { "eu-west-2" }
    end

    trait :webhook do
      formats { %w[json] }

      delivery_method { "webhook" }
      webhook_url { Faker::Internet.url(scheme: "https") }
      webhook_endpoint_id { "webhook_#{SecureRandom.uuid.delete('-')}" }
      webhook_signing_secret_version { 1 }
      delivery_reference { "msg_#{SecureRandom.uuid}" }
    end

    trait :not_sent do
      delivery_reference { nil }
    end

    trait :pending do
      delivered_at { nil }
      failed_at { nil }
    end

    trait :delivered do
      delivered_at { created_at + 5.minutes }
      failed_at { nil }
    end

    trait :failed do
      delivered_at { nil }
      failed_at { created_at + 5.minutes }
      failure_reason { "example" }
    end

    trait :bounced do
      transient do
        bounce_type { "Permanent" }
      end

      failed
      failure_reason { "bounced" }
      failure_details { { "bounceType" => bounce_type } }
    end

    trait :delivered_after_failure do
      failed_at { created_at + 5.minutes }
      delivered_at { created_at + 10.minutes }
      failure_reason { "example" }
    end

    trait :delivered_after_bounce do
      delivered_after_failure
      failure_reason { "bounced" }
    end

    trait :failed_after_delivery do
      delivered_at { created_at + 5.minutes }
      failed_at { created_at + 10.minutes }
      failure_reason { "example" }
    end

    trait :bounced_after_delivery do
      failed_after_delivery
      failure_reason { "bounced" }
    end

    trait :with_submissions do
      transient do
        submissions_count { 2 }
        form_id { 101 }
      end

      submissions do
        Array.new(submissions_count) { association(:submission, form_id:) }
      end
    end

    trait :immediate do
      submissions_count { 1 }
      with_submissions

      delivery_schedule { "immediate" }
    end

    trait :daily_scheduled_delivery do
      with_submissions

      delivery_schedule { "daily" }
      batch_begin_at { created_at.beginning_of_day }
    end

    trait :weekly_scheduled_delivery do
      with_submissions

      delivery_schedule { "weekly" }
      batch_begin_at { (created_at - 7.days).beginning_of_day }
    end
  end
end
