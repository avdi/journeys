# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # A `provide`'s value, or a callable computing it from the journey: the
      # answer every ask of its address reads. A callable is called with the
      # journey; anything else is the answer.
      Provided = Data.define(:value_or_callable) do
        # :reek:ManualDispatch — a value-or-callable provision is the seam's
        # own contract.
        def answer(_address, journey:)
          value_or_callable.respond_to?(:call) ? value_or_callable.call(journey) : value_or_callable
        end
      end
    end
  end
end
