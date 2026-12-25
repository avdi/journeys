class Checkout::Record < ApplicationRecord
  include Journeys::ActiveRecordHaven::Record

  self.table_name = "checkouts"
  persists "Checkout"
end
