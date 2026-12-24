# frozen_string_literal: true

module Journeys
  module Journey
    # How far a clock moves (ADR-0040): `elapse(30)` lets thirty seconds pass,
    # `elapse(to: t)` names the instant outright, earlier or later than now.
    # Exactly one of the two, so every clock that moves refuses the same way.
    class Elapse < Data.define(:seconds, :to)
      ONE_OR_THE_OTHER = "elapse takes a duration or to: an instant"

      # :reek:NilCheck — which of the two was given is the whole question.
      def self.of(seconds = nil, to: nil)
        raise ArgumentError, ONE_OR_THE_OTHER if seconds.nil? == to.nil?

        new(seconds:, to:)
      end

      def from(now) = to || (now + seconds)
    end
  end
end
