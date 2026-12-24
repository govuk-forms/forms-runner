class AddWebhookSigningSecretColumnsToDeliveries < ActiveRecord::Migration[8.1]
  def change
    change_table :deliveries, bulk: true do |t|
      t.string :webhook_endpoint_id
      t.integer :webhook_signing_secret_version
    end
  end
end
