# frozen_string_literal: true

require "json"
require "pathname"
require "time"
require "journeys/sweep"

# The sweep's collection half: the suite is the only place that can say what
# was actually walked, and this is what watches it happen. Two channels,
# because they come from two different places: ordinary journey events
# (`:need_resolved`, `:effect_enacted`, `:excursion_started`) reach every
# journey regardless of harness, through the **process-wide** listener below;
# trials, full walks, and untested-seam findings are bench-specific concepts
# the harness itself computes, and are reported directly (`record_trial`,
# `record_default_walk`, `record_seam`) rather than inferred from a listener
# payload.
#
# The process-wide listener sits on the ambient outfit rather than a
# per-example one, so it is watching before the first example and still
# watching after the last — every example's outfit derives from this one,
# and a derivation carries its parent's listeners down.
#
# What it takes is names: which class's `:default` walk reached its end,
# which stage of which class a trial walked and which seam it passed through,
# and where an inline read, an effect, or an excursion were seen crossing.
# Never a value: this record is written to a file.
# :reek:TooManyConstants — one constant per fixed fact this module names
# once and reuses: two roots, two report-mode labels, and two lambdas
# scoping the atlas.
module JourneySweep
  SPEC_ROOT = File.expand_path("spec").freeze
  FRAMEWORK_ROOT = File.expand_path("..", __dir__).freeze

  RECORD_PATH = Pathname(File.expand_path("tmp/journeys/sweep.json"))
  STRICT = "strict"
  PARTIAL = "partial run; sweep not enforced"

  # :reek:TooManyInstanceVariables — one register per thing nothing declares.
  class Listener
    DEFAULT_RUNGS = %i[declared raw].freeze

    def initialize
      @trials = []
      @full_walks = Set.new
      @inline_reads = Set.new
      @enacted = Set.new
      @excursed = Set.new
      @untested_seams = []
    end

    # :reek:ControlParameter — branching on the event is the listener protocol.
    def call(event, journey, **payload)
      case event
      when :need_resolved     then resolved(journey, payload)
      when :effect_enacted    then crossed(@enacted, journey, payload[:effect])
      when :excursion_started then crossed(@excursed, journey, payload[:address])
      end
    end

    def trial(**attrs) = @trials << attrs

    def default_walk(klass)
      return unless (walked_class = named(klass))

      @full_walks << walked_class
    end

    def seam(**attrs) = @untested_seams << attrs

    def record
      Journeys::Journey::Sweep::Record.from(
        trials: @trials, full_walks: @full_walks.to_a.sort,
        inline_reads: @inline_reads.to_a, enacted: @enacted.to_a,
        excursed: @excursed.to_a, untested_seams: @untested_seams
      )
    end

    private

    def resolved(journey, payload)
      need, via = payload.values_at(:need, :via)
      return unless via == :inline || declared_default?(journey, need, via)

      crossed(@inline_reads, journey, need)
    end

    # A declared need names no stage, so, like an inline read, the suite
    # watching its default run is the only record of where.
    # :reek:UtilityFunction — what the journey declared is the journey's to say.
    def declared_default?(journey, need, via)
      DEFAULT_RUNGS.include?(via) && journey.journey_declarations.needs.key?(need)
    end

    # :reek:FeatureEnvy — where a journey stands and what it is are exactly
    # what a crossing is made of.
    def crossed(register, journey, name)
      return unless (crossing_class = named(journey.class))
      return unless attributable?(journey)

      register << { journey_class: crossing_class, stage: journey.cursor, name: }
    end

    # A crossing is filed under the stage the journey stands on, which only
    # answers for an edge the machinery drove. `:finished` is the common
    # case, and it is on nobody's itinerary: filing there would charge a
    # class for an edge no trial could ever answer for.
    # :reek:UtilityFunction — where a journey stands is the journey's to say.
    def attributable?(journey) = journey.__send__(:journey_known_stage?, journey.cursor)

    # An anonymous class is a spec fixture the sweep never charts, so
    # recording one would write an object address into a file and account
    # for nothing.
    # :reek:UtilityFunction — asking a class its name is the class's business.
    def named(journey_class) = journey_class.name
  end

  module_function

  def listener = @listener ||= Listener.new

  def install
    journey = Journeys::Journey
    outfit = journey.default_outfit
    journey.default_outfit = outfit.with(listeners: outfit.listeners + [listener])
  end

  def record_trial(**attrs) = listener.trial(**attrs)

  def record_default_walk(klass) = listener.default_walk(klass)

  def record_seam(**attrs) = listener.seam(**attrs)

  def finish
    sweep = swept
    write(sweep)
    warn(sweep)
    enforce(sweep)
  end

  def swept
    Journeys::Journey::Sweep
      .new(atlas: Journeys::Journey.atlas, walked: listener.record,
           scope: scope_for_this_run)
      .tap(&:traverse!)
  end

  # A journey the framework ships, which is narrower than a journey that can be
  # named: a fixture declared as a real constant at the top of a spec file
  # answers the framework's own question perfectly well, and is still not
  # something anybody owes an account for. Where the class was written
  # settles it.
  SHIPPED = lambda do |journey_class|
    next false unless Journeys::Journey::Sweep::APPLICATION.call(journey_class)

    source = JourneySweep.written_in(journey_class.name)
    source.nil? || !source.start_with?(SPEC_ROOT)
  end

  # A whole-suite run can say a class charts no findings because nothing
  # walked it; a narrowed run — one file, a `--tag` — cannot tell "nothing
  # walked it" from "this run never touched it at all", so it charts only
  # what its own record has some evidence for. Without this, a single-file
  # run reports every other shipped journey class as entirely unshaken —
  # true of the whole suite's run order, never of the file actually run.
  def scope_for_this_run
    return SHIPPED if whole_suite?

    record = listener.record
    ->(journey_class) { SHIPPED.call(journey_class) && record.touched?(journey_class) }
  end

  # The file a class was written in. A class the framework built for an inline
  # excursion is set on the class that declared it, and names the framework's
  # own file as its source, so the owner is the one that can answer: drop the
  # last segment and ask again, as far up as it takes.
  def written_in(name)
    segments = name.split("::")
    until segments.empty?
      source, = Object.const_source_location(segments.join("::"))
      return source if source && !source.start_with?(FRAMEWORK_ROOT)

      segments.pop
    end
  end

  def write(sweep)
    RECORD_PATH.dirname.mkpath
    RECORD_PATH.write(JSON.pretty_generate(recorded(sweep)))
  end

  def recorded(sweep)
    record = listener.record
    { recorded_at: Time.now.utc.iso8601,
      trials: record.trials.map(&:to_h),
      full_walks: record.full_walks,
      inline_reads: record.inline_reads.map(&:to_h),
      enacted: record.enacted.map(&:to_h),
      excursed: record.excursed.map(&:to_h),
      untested_seams: record.untested_seams.map(&:to_h),
      report: sweep.to_s }
  end

  # Strict mode is a claim about the whole atlas, and a quarter of the suite
  # cannot make it: the stages the other three quarters walk would all read
  # as missing. So a narrowed run says what it found and refuses to enforce
  # it.
  def enforce(sweep)
    return unless ENV["JOURNEY_SWEEP"] == STRICT
    return warn(PARTIAL) unless whole_suite?
    return if sweep.all_accounted_for?

    raise sweep.tally
  end

  def whole_suite?
    config = RSpec.configuration
    world = RSpec.world
    config.files_to_run.to_set == every_spec_file(config) &&
      world.inclusion_filter.empty? && !world.wants_to_quit
  end

  def every_spec_file(config)
    config.__send__(:get_files_to_run, [config.default_path]).to_set
  end
end

RSpec.configure do |config|
  config.before(:suite) { JourneySweep.install }
  config.before(:suite) { JourneyTestBenchSupport.sweep = JourneySweep }
  config.after(:suite)  { JourneySweep.finish }
end
