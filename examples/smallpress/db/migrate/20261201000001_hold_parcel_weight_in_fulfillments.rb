class HoldParcelWeightInFulfillments < ActiveRecord::Migration[8.1]
  def change
    add_column :fulfillments, :parcel_weight_grams, :text
  end
end
