# frozen_string_literal: true

module Journeys
  module Journey
    # A bound is a named value saying where a drive stops: `To` (the cursor
    # parks on the named stage, about to run it) or `Through` (the named
    # stage has just committed, unsnagged). `Drive` merges the `to:`/`through:`
    # a call site named with whatever standing bound the journey itself
    # carries (`Journey#journey_bound`) and stops at the first one that holds
    # (see ADR-0029).
    #
    # `attempted: nil` is how a caller asks "does this already hold, before
    # any step?" — the pre-loop check a drive makes before running anything.
    #
    # A bound does not decide the checkpoint-vs-stage distinction (a
    # checkpoint is a `TestBench` verb, never a traversal event) or the
    # reached-while-snagged rule (a bare stage reached while snagged is not
    # "reached"). Both belong to `TestBench::Retrace#check_stage!`.
    #
    # Shares the same family-plus-`for` shape as `TestBench::Expectation`
    # (see ADR-0027).
    class Bound
      def self.to(stage) = To.new(stage)
      def self.through(stage) = Through.new(stage)

      attr_reader :stage

      def initialize(stage) = @stage = stage.to_sym

      def stops?(_journey, _attempted) = raise NotImplementedError, "#{self.class} must answer stops?"

      def description = raise NotImplementedError, "#{self.class} must answer description"

      class To < Bound
        def stops?(journey, _attempted) = journey.journey_cursor == stage

        def description = "to: #{stage.inspect}"
      end

      class Through < Bound
        # :reek:FeatureEnvy — reading the journey's own error state is the job.
        # :reek:ControlParameter — the attempted stage naming this bound's own is the point.
        def stops?(journey, attempted) = attempted == stage && !journey.journey_error?

        def description = "through: #{stage.inspect}"
      end
    end
  end
end
