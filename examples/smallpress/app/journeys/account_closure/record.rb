class AccountClosure::Record < ApplicationRecord
  include Journeys::ActiveRecordHaven::Record

  self.table_name = "account_closures"
  persists "AccountClosure"
end
