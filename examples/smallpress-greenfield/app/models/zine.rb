class Zine < ApplicationRecord
  GRAMS_PER_PAGE = 2

  validates :title, presence: true
  validates :price_cents, :page_count, numericality: { only_integer: true, greater_than: 0 }

  def weight_grams
    page_count * GRAMS_PER_PAGE
  end
end
