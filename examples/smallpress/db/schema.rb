# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_20_000001) do
  create_table "account_closures", force: :cascade do |t|
    t.integer "customer_id", null: false
    t.text "log"
    t.string "stage"
    t.text "error_message"
    t.string "abandonment_reason"
    t.boolean "failed", default: false, null: false
    t.text "enacted"
    t.integer "snapshot_schema_version"
    t.integer "lock_version", default: 0, null: false
    t.datetime "ended_at"
    t.text "wake_key"
    t.datetime "wake_at"
    t.text "wake_description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["customer_id"], name: "index_account_closures_on_customer_id", unique: true
  end

  create_table "cancellations", force: :cascade do |t|
    t.integer "order_id", null: false
    t.text "log"
    t.string "stage"
    t.text "error_message"
    t.string "abandonment_reason"
    t.boolean "failed", default: false, null: false
    t.text "enacted"
    t.integer "snapshot_schema_version"
    t.integer "lock_version", default: 0, null: false
    t.datetime "ended_at"
    t.text "wake_key"
    t.datetime "wake_at"
    t.text "wake_description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["order_id"], name: "index_cancellations_on_order_id", unique: true
  end

  create_table "checkouts", force: :cascade do |t|
    t.integer "order_id", null: false
    t.text "log"
    t.string "stage"
    t.text "error_message"
    t.string "abandonment_reason"
    t.boolean "failed", default: false, null: false
    t.text "enacted"
    t.integer "snapshot_schema_version"
    t.integer "lock_version", default: 0, null: false
    t.datetime "ended_at"
    t.text "wake_key"
    t.datetime "wake_at"
    t.text "wake_description"
    t.text "next_leg"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["order_id"], name: "index_checkouts_on_order_id", unique: true
  end

  create_table "customers", force: :cascade do |t|
    t.string "name", null: false
    t.string "email", null: false
    t.string "address_line", null: false
    t.string "city", null: false
    t.string "region"
    t.string "postal_code", null: false
    t.string "country", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "closed_at"
  end

  create_table "fulfillments", force: :cascade do |t|
    t.integer "order_id", null: false
    t.text "log"
    t.string "stage"
    t.text "error_message"
    t.string "abandonment_reason"
    t.boolean "failed", default: false, null: false
    t.text "enacted"
    t.integer "snapshot_schema_version"
    t.integer "lock_version", default: 0, null: false
    t.datetime "ended_at"
    t.text "wake_key"
    t.datetime "wake_at"
    t.text "wake_description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "print_outages"
    t.text "print_runs"
    t.text "print_tally"
    t.text "parcel_weight_grams"
    t.text "shipment"
    t.index ["order_id"], name: "index_fulfillments_on_order_id", unique: true
  end

  create_table "line_items", force: :cascade do |t|
    t.integer "order_id", null: false
    t.integer "zine_id", null: false
    t.integer "quantity", null: false
    t.integer "unit_price_cents", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "print_vendor"
    t.index ["order_id"], name: "index_line_items_on_order_id"
    t.index ["zine_id"], name: "index_line_items_on_zine_id"
  end

  create_table "orders", force: :cascade do |t|
    t.integer "customer_id", null: false
    t.string "card_token", null: false
    t.integer "total_cents", default: 0, null: false
    t.string "payment_charge_id"
    t.string "label_id"
    t.string "tracking_number"
    t.datetime "paid_at"
    t.datetime "shipped_at"
    t.datetime "cancelled_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["customer_id"], name: "index_orders_on_customer_id"
  end

  create_table "payment_gateway_charges", force: :cascade do |t|
    t.string "reference", null: false
    t.string "card_token", null: false
    t.integer "amount_cents", null: false
    t.string "outcome", null: false
    t.string "idempotency_key"
    t.datetime "refunded_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["idempotency_key"], name: "index_payment_gateway_charges_on_idempotency_key", unique: true
    t.index ["reference"], name: "index_payment_gateway_charges_on_reference", unique: true
  end

  create_table "print_vendor_jobs", force: :cascade do |t|
    t.string "reference", null: false
    t.string "order_reference", null: false
    t.string "idempotency_key"
    t.boolean "rejected", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "vendor", default: "PrintVendor", null: false
    t.index ["reference"], name: "index_print_vendor_jobs_on_reference", unique: true
    t.index ["vendor", "idempotency_key"], name: "index_print_vendor_jobs_on_vendor_and_idempotency_key", unique: true
  end

  create_table "shipping_carrier_labels", force: :cascade do |t|
    t.string "reference", null: false
    t.string "tracking_number", null: false
    t.string "recipient", null: false
    t.integer "weight_grams", null: false
    t.string "idempotency_key"
    t.datetime "voided_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["idempotency_key"], name: "index_shipping_carrier_labels_on_idempotency_key", unique: true
    t.index ["reference"], name: "index_shipping_carrier_labels_on_reference", unique: true
  end

  create_table "simulated_outages", force: :cascade do |t|
    t.string "service", null: false
    t.integer "remaining_calls", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "status_events", force: :cascade do |t|
    t.integer "order_id", null: false
    t.string "journey", null: false
    t.string "event", null: false
    t.string "stage"
    t.string "reason"
    t.datetime "created_at", null: false
    t.index ["order_id"], name: "index_status_events_on_order_id"
  end

  create_table "zines", force: :cascade do |t|
    t.string "title", null: false
    t.integer "price_cents", null: false
    t.integer "page_count", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  add_foreign_key "account_closures", "customers"
  add_foreign_key "cancellations", "orders"
  add_foreign_key "checkouts", "orders"
  add_foreign_key "fulfillments", "orders"
  add_foreign_key "line_items", "orders"
  add_foreign_key "line_items", "zines"
  add_foreign_key "orders", "customers"
  add_foreign_key "status_events", "orders"
end
