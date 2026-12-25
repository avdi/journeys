class LineItem < ApplicationRecord
  belongs_to :order
  belongs_to :zine

  validates :quantity, numericality: { only_integer: true, greater_than: 0 }

  def subtotal_cents
    quantity * unit_price_cents
  end

  def weight_grams
    quantity * zine.weight_grams
  end
end
