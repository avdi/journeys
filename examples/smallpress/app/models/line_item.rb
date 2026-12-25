class LineItem < ApplicationRecord
  belongs_to :order
  belongs_to :zine

  validates :quantity, numericality: { only_integer: true, greater_than: 0 }

  def reference
    "#{order.reference}-#{id}"
  end

  def print_item
    { title: zine.title, page_count: zine.page_count, quantity: quantity }
  end

  def subtotal_cents
    quantity * unit_price_cents
  end

  def weight_grams
    quantity * zine.weight_grams
  end
end
