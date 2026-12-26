# frozen_string_literal: true

require "journeys/sweep/finding"
require "journeys/sweep/record"
require "journeys/sweep/chart"
require "journeys/sweep/accounting"
require "journeys/sweep/report"

module Journeys
  module Journey
    # The accounting pass over the atlas: every stage no trial walked, every
    # edge whose production default was never passed through, every journey
    # nobody walked end to end, and every stage every trial only ever
    # hand-waved past.
    #
    # **A sweep cannot invent a fixture.** It diffs what classes declare against
    # the trials a suite's walks actually recorded, so what it answers is what is
    # missing rather than what is wrong. That is also why it is a journey: the
    # three stages are the three passes, and a half-swept atlas is readable at
    # the stage it stopped on.
    #
    # **Names and keys, never values.** Everything a sweep reads about a walk is
    # a class name, a stage name, an edge name or a member key, which is what
    # lets the record ride a file between the suite that made it and the
    # `journeys:sweep` task that reads it back.
    class Sweep
      include Journey

      FRAMEWORK = "#{Journey.name}::".freeze

      # A sweep is about the journeys an application has files for, and the
      # question that settles it is whether a name can be written at the top of
      # a spec file and reach this class. Everything is on the atlas, so three
      # kinds of class fail that question and all fail it the same way: an
      # anonymous spec fixture, a child a fixture generated for itself (which
      # wears its owner's object address in its own name), and a fixture whose
      # stubbed constant went away with the example that stubbed it.
      #
      # Two more kinds are excluded on purpose rather than by that test: the
      # journeys under `Journeys::Journey::` are the framework, accounting
      # for itself, and a class that declares `abstract` answers for nothing
      # on its own — its concrete descendants are on the atlas too, and it is
      # their itinerary the sweep charts.
      APPLICATION = lambda do |journey_class|
        named = journey_class.name
        next false if named.nil? || named.start_with?(FRAMEWORK)
        next false if journey_class.journey_abstract?

        Object.const_get(named).equal?(journey_class)
      rescue NameError
        false
      end

      attr_reader :charts, :findings

      def initialize(atlas:, walked: Record.none, scope: APPLICATION)
        @atlas = atlas
        @walked = Record.from(walked)
        @scope = scope
        @charts = []
        @findings = []
        @report = Report.new(findings: @findings)
      end

      def all_accounted_for? = findings.none?(&:strict?)

      def to_s = @report.to_s

      # The one line a strict run refuses on, and the last line of the report.
      def tally = @report.tally

      private

      stage def chart
        @charts = @atlas.select {|journey_class| @scope.call(journey_class) }
          .sort_by(&:name)
          .map {|journey_class| charted(journey_class) }
      end

      stage def account = @findings = @charts.flat_map {|chart| accounted(chart) }

      stage def report = @report = Report.new(findings: @findings)

      def accounted(chart) = Accounting.new(chart:, record: @walked).findings

      def charted(journey_class)
        Chart.of(journey_class, inline_reads: @walked.inline_reads_of(journey_class))
      end
    end
  end
end
