class Cancellation::Record < ApplicationRecord
  include Journeys::ActiveRecordHaven::Record

  self.table_name = "cancellations"
  persists "Cancellation"
end
