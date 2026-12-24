# frozen_string_literal: true

require "delegate"
require "journeys/haven_registry"

module Journeys
  module Journey
    class TestBench
      class StoreFaults
        # The registry an example writes its durable runs through: the one
        # below it, each haven it answers wrapped in that example's
        # `RefusingHaven`. Registering reaches the registry below, so a class
        # registered mid-example is wrapped when it is next looked up, and
        # `havens` answers the havens below, unwrapped.
        class RefusingRegistry < DelegateClass(Journey::HavenRegistry)
          def initialize(registry, faults:)
            super(registry)
            @store_faults = faults
          end

          def refuses_for?(faults) = @store_faults.equal?(faults)

          def for(klass) = @store_faults.refusing(__getobj__.for(klass))

          # A nested registry (`with_memory_havens`) keeps refusing.
          def with(entries) = self.class.new(__getobj__.with(entries), faults: @store_faults)

          def register(class_name, haven)
            __getobj__.register(class_name, haven)
            self
          end
        end
      end
    end
  end
end
