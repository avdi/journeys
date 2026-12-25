class Order < ApplicationRecord
  belongs_to :customer
  has_many :line_items, dependent: :destroy

  validates :card_token, presence: true
  validates :line_items, presence: true

  def reference
    format("SP-%06d", id)
  end

  def record_payment(charge_id)
    update!(payment_charge_id: charge_id, paid_at: Time.current)
  end

  def record_printing(vendor)
    update!(print_vendor: vendor)
  end

  def record_shipment(label_id:, tracking_number:, shipped_at:)
    update!(label_id:, tracking_number:, shipped_at:)
  end

  def record_cancellation(cancelled_at)
    update!(cancelled_at:)
  end

  def print_items
    line_items.map { |item| { title: item.zine.title, page_count: item.zine.page_count, quantity: item.quantity } }
  end

  def weight_grams
    line_items.sum(&:weight_grams)
  end
end
