class AddUniqueIndexToDeliveryReferences < ActiveRecord::Migration[8.1]
  def change
    remove_index :deliveries, :delivery_reference, name: "index_deliveries_on_delivery_reference"
    add_index :deliveries, :delivery_reference, unique: true, name: "index_deliveries_on_delivery_reference"
  end
end
