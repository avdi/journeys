# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # The bench's minter (ADR-0038): 1, 2, 3, … per name, for as long as
      # the scout that holds it lives, so a spec names the nth ask
      # (`provide(:x, 2) { … }`, `fail_at(:x, 3)`), and the count survives a
      # crash's resume on the same scout. The bench drives fibers, never
      # threads, so the count takes no lock.
      class SequentialMinter
        def initialize = @counts = Hash.new(0)

        def mint(name) = @counts[name] += 1
      end
    end
  end
end
