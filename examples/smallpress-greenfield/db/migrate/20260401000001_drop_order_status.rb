class DropOrderStatus < ActiveRecord::Migration[8.1]
  def change
    remove_index :orders, :status
    remove_column :orders, :status, :string, null: false, default: "pending"
  end
end
