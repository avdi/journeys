class AddPrintJobToFulfillments < ActiveRecord::Migration[8.1]
  def change
    add_column :fulfillments, :print_job_id, :text
    add_column :fulfillments, :print_requested_at, :text
  end
end
