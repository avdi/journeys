class Customer < ApplicationRecord
  has_many :orders, dependent: :restrict_with_exception

  validates :name, :email, :address_line, :city, :postal_code, :country, presence: true

  def close(closed_at)
    update!(closed_at:)
  end

  def shipping_address
    [ name, address_line, "#{city}, #{region} #{postal_code}".squish, country ].join("\n")
  end
end
