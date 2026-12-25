class Fulfillment::Record < ApplicationRecord
  include Journeys::ActiveRecordHaven::Record

  self.table_name = "fulfillments"
  persists "Fulfillment"
end
