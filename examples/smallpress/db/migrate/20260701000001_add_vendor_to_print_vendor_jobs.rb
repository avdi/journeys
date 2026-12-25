class AddVendorToPrintVendorJobs < ActiveRecord::Migration[8.1]
  def change
    add_column :print_vendor_jobs, :vendor, :string, null: false, default: "PrintVendor"

    remove_index :print_vendor_jobs, :idempotency_key, unique: true
    add_index :print_vendor_jobs, %i[vendor idempotency_key], unique: true
  end
end
