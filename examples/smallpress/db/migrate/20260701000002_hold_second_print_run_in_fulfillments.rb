class HoldSecondPrintRunInFulfillments < ActiveRecord::Migration[8.1]
  def change
    add_column :fulfillments, :print_outages, :text
    add_column :fulfillments, :reprint_run, :text
  end
end
