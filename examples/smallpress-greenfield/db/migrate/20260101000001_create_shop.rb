class CreateShop < ActiveRecord::Migration[8.1]
  def change
    create_table :customers do |t|
      t.string :name, null: false
      t.string :email, null: false
      t.string :address_line, null: false
      t.string :city, null: false
      t.string :region
      t.string :postal_code, null: false
      t.string :country, null: false
      t.timestamps
    end

    create_table :zines do |t|
      t.string :title, null: false
      t.integer :price_cents, null: false
      t.integer :page_count, null: false
      t.timestamps
    end

    create_table :orders do |t|
      t.references :customer, null: false, foreign_key: true
      t.string :status, null: false, default: "pending"
      t.string :card_token, null: false
      t.integer :total_cents, null: false, default: 0
      t.string :payment_charge_id
      t.string :print_job_id
      t.string :print_vendor
      t.datetime :print_requested_at
      t.integer :print_poll_attempts, null: false, default: 0
      t.string :label_id
      t.string :tracking_number
      t.string :failure_reason
      t.datetime :paid_at
      t.datetime :shipped_at
      t.datetime :cancelled_at
      t.timestamps
    end
    add_index :orders, :status

    create_table :line_items do |t|
      t.references :order, null: false, foreign_key: true
      t.references :zine, null: false, foreign_key: true
      t.integer :quantity, null: false
      t.integer :unit_price_cents, null: false
      t.timestamps
    end
  end
end
