module Smallpress::OrderJourney
  extend ActiveSupport::Concern

  included do
    include Journeys::Journey::Durable
    include Smallpress::Journeying

    field :order_id, required: true

    need(:order) { orders.find(order_id) }
  end

  class_methods do
    def for_order(order)
      record = self::Record.find_by(order_id: order.id)
      record && find(record.id)
    end
  end
end
