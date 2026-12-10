FactoryBot.define do
  factory :delivery_configuration, class: DataStruct do
    delivery_method { "email" }
    delivery_schedule { "immediate" }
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

    trait :immediate_email do
      email
      delivery_schedule { "immediate" }
    end

    trait :immediate_s3 do
      s3
      delivery_schedule { "immediate" }
    end

    trait :daily_email do
      delivery_method { "email" }
      delivery_schedule { "daily" }
      formats { %w[csv] }
    end

    trait :weekly_email do
      delivery_method { "email" }
      delivery_schedule { "weekly" }
      formats { %w[csv] }
    end
  end
end
