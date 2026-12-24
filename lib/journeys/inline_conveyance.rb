# frozen_string_literal: true

module Journeys
  module Journey
    # The default conveyance: a bare stepping generator over the journey. With a
    # block, yields each attempted stage name until the journey is at rest;
    # without one, returns a lazy Enumerator of steps, which is what a
    # `to:`/`through:` target and a hand-driving caller step through.
    #
    # Post-test loop (rather than a pre-test `until`): a snagged
    # journey's error register is still set when traverse is called again to
    # retry it, so the rest-check must run *after* the attempt, not before —
    # otherwise a retry would never step at all.
    #
    # A succession is picked up here rather than by the caller (ADR-0016): a
    # journey that reached `:finished` having handed its remaining work on is not
    # done, it has moved, so the conveyance moves with it. That is what keeps
    # `relay` a tail call rather than a return-value protocol.
    class InlineConveyance
      # :reek:ControlParameter — a blockless call wants the enumerator, the same
      # fork `FiberConveyance#call` makes.
      # :reek:FeatureEnvy — stepping the journey is the whole job.
      def call(journey, &block)
        return enum_for(:call, journey) unless block

        loop do
          yield(journey.journey_do_stage)
          finished = journey.journey_finished?
          successor = finished ? journey.journey_successor : nil
          next journey = successor if successor
          next if journey.journey_waiting? && journey.journey_attend == :proceed

          break if journey.journey_halted?
        end
      end
    end
  end
end
