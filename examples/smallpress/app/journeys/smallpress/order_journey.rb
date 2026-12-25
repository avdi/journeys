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

    def order_ids_in_flight(order_ids) = self::Record.journey_in_flight.where(order_id: order_ids).pluck(:order_id)

    def order_ids_abandoned(order_ids, reason) = self::Record.where(order_id: order_ids, abandonment_reason: reason).pluck(:order_id)
  end
end
