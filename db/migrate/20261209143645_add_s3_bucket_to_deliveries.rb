class AddS3BucketToDeliveries < ActiveRecord::Migration[8.1]
  def change
    change_table(:deliveries, bulk: true) do |t|
      t.column :s3_bucket_aws_account_id, :string
      t.column :s3_bucket_name, :string
      t.column :s3_bucket_region, :string
    end
  end
end
