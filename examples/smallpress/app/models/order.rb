class Order < ApplicationRecord
  STATUSES = %w[pending paid printing printed shipped cancelled].freeze
  SADDLE_STITCH_PAGE_LIMIT = 48
  CANCELLABLE_STATUSES = %w[paid printing printed].freeze

  belongs_to :customer
  has_many :line_items, dependent: :destroy

  validates :status, inclusion: { in: STATUSES }
  validates :card_token, presence: true
  validates :line_items, presence: true

  def reference
    format("SP-%06d", id)
  end

  def record_payment(charge_id)
    update!(status: "paid", payment_charge_id: charge_id, paid_at: Time.current)
  end

  def record_printing
    update!(status: "printing", print_vendor: thick_zine? ? "perfect-bound-press" : "staple-and-fold")
  end

  def record_printed
    update!(status: "printed")
  end

  def print_items
    line_items.map { |item| { title: item.zine.title, page_count: item.zine.page_count, quantity: item.quantity } }
  end

  def cancellable?
    CANCELLABLE_STATUSES.include?(status)
  end

  def weight_grams
    line_items.sum(&:weight_grams)
  end

  private

  def thick_zine?
    line_items.any? { |item| item.zine.page_count > SADDLE_STITCH_PAGE_LIMIT }
  end
end
