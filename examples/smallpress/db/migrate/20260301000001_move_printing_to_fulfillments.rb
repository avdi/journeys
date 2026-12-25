class MovePrintingToFulfillments < ActiveRecord::Migration[8.1]
  def change
    add_column :fulfillments, :print_job_id, :text
    add_column :fulfillments, :print_requested_at, :text

    remove_column :orders, :print_job_id, :string
    remove_column :orders, :print_requested_at, :datetime
    remove_column :orders, :print_poll_attempts, :integer, null: false, default: 0
    remove_column :orders, :failure_reason, :string
  end
end
