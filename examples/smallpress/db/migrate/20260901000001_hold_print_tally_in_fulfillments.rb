class HoldPrintTallyInFulfillments < ActiveRecord::Migration[8.1]
  def change
    add_column :fulfillments, :print_tally, :text
  end
end
