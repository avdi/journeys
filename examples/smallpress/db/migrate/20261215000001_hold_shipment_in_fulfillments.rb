class HoldShipmentInFulfillments < ActiveRecord::Migration[8.1]
  def change
    add_column :fulfillments, :shipment, :text
  end
end
