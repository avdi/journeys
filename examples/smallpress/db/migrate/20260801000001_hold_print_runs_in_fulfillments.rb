class HoldPrintRunsInFulfillments < ActiveRecord::Migration[8.1]
  def change
    add_column :fulfillments, :print_runs, :text

    remove_column :fulfillments, :print_run, :text
    remove_column :fulfillments, :reprint_run, :text

    add_column :line_items, :print_vendor, :string
    remove_column :orders, :print_vendor, :string
  end
end
