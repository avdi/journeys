# frozen_string_literal: true

require "delegate"
require "journeys/haven"

module Journeys
  module Journey
    class TestBench
      class StoreFaults
        # A haven whose every lodging is a `RefusingLodging`: the one it
        # lodges a new run in, and the one a run it restores was lodged in,
        # re-lodged before the run is handed back. Every other verb of the
        # protocol is forwarded, `refusal` among them, so a refusal is
        # classified by the haven below.
        class RefusingHaven < DelegateClass(Journey::Haven)
          def initialize(haven, faults:)
            super(haven)
            @faults = faults
          end

          def lodge(journey) = refusing_lodging(super, journey, on_disk: nil)

          # :reek:FeatureEnvy — re-lodging the run it restored is the job.
          def restore(klass, id)
            super.tap do |journey|
              on_disk = journey.journey_cursor
              journey.journey_lodge_in(refusing_lodging(journey.journey_lodging, journey, on_disk:))
            end
          end

          private

          def refusing_lodging(lodging, journey, on_disk:)
            RefusingLodging.new(lodging, journey:, haven: self, faults: @faults, on_disk:)
          end
        end
      end
    end
  end
end
