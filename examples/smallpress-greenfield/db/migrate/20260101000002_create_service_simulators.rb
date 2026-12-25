class CreateServiceSimulators < ActiveRecord::Migration[8.1]
  def change
    create_table :payment_gateway_charges do |t|
      t.string :reference, null: false, index: { unique: true }
      t.string :card_token, null: false
      t.integer :amount_cents, null: false
      t.string :outcome, null: false
      t.string :idempotency_key, index: { unique: true }
      t.datetime :refunded_at
      t.timestamps
    end

    create_table :print_vendor_jobs do |t|
      t.string :reference, null: false, index: { unique: true }
      t.string :order_reference, null: false
      t.string :idempotency_key, index: { unique: true }
      t.boolean :rejected, null: false, default: false
      t.timestamps
    end

    create_table :shipping_carrier_labels do |t|
      t.string :reference, null: false, index: { unique: true }
      t.string :tracking_number, null: false
      t.string :recipient, null: false
      t.integer :weight_grams, null: false
      t.string :idempotency_key, index: { unique: true }
      t.datetime :voided_at
      t.timestamps
    end

    create_table :simulated_outages do |t|
      t.string :service, null: false
      t.integer :remaining_calls, null: false
      t.timestamps
    end
  end
end
