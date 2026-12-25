# Makes the next few calls to a simulated outside service fail.
class SimulatedOutage < ApplicationRecord
  scope :ongoing, -> { where("remaining_calls > 0") }

  def self.start(service, calls:)
    create!(service: service, remaining_calls: calls)
  end

  def self.strikes?(service)
    outage = ongoing.find_by(service: service)
    outage&.decrement!(:remaining_calls)
    outage.present?
  end
end
