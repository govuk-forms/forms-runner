class AddSubmissionEmailToDeliveries < ActiveRecord::Migration[8.1]
  def change
    add_column :deliveries, :submission_email, :text
  end
end
