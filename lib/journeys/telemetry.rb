# frozen_string_literal: true

# The label primitive and the error vocabulary, neither of which reaches the
# framework itself: `Journey.class_label` depends on nothing, and `journey/errors`
# depends only on it. Requiring the framework here would be circular — it is
# mid-`include Telemetry` when this file loads.
require "journeys/class_label"
require "journeys/errors"
require "journeys/flight"

module Journeys
  # :reek:BooleanParameter
  # :reek:DataClump
  module Telemetry
    # Swallows every event and yields a span that records nothing: what the
    # framework emits to until a host names its own adapter.
    class NullAdapter
      # Answers every span verb (`finish`, `[]=`, `incr`) with nil.
      class NullSpan < BasicObject
        def method_missing(*, **) = nil
        def respond_to_missing?(*) = true
      end

      def emit(*, **) = nil
      def trace(*, **) = yield(NullSpan.new)
      def start_span(*, **) = NullSpan.new
    end

    NULL_ADAPTER = NullAdapter.new
    SILENT_REPORTER = ->(*, **) {}
    private_constant :NULL_ADAPTER, :SILENT_REPORTER

    class << self
      # Each a callable, asked on every use, so a host whose adapter varies by
      # request or fiber answers with the one current at the time:
      #
      #   Journeys::Telemetry.adapter_source = -> { MyApp.telemetry }
      #   Journeys::Telemetry.error_reporter_source = -> { MyApp.error_reporter }
      attr_writer :adapter_source, :error_reporter_source

      def adapter = @adapter_source ? @adapter_source.call : NULL_ADAPTER
      def error_reporter = @error_reporter_source ? @error_reporter_source.call : SILENT_REPORTER
    end

    # What `emit` adds to every event beside the caller's own attributes: the
    # emitting class, the run the event is about, and the root of the drive.
    ENVELOPE_KEYS = %i[source journey journey_id root_journey root_journey_id].freeze

    # What an event names a refusal by: for a store's error, the class the
    # store refused with, which is what a reader acts on; for anything else,
    # its own class. Never its message, which can quote the row.
    def self.refused_class(error) = error.try(:refused_by) || error.class

    private

    def refused_class(error) = Telemetry.refused_class(error)

    # `source:` is the class that emitted the event, and `Journey.class_label`
    # is how a class says what it is: `self.class.name` is nil for an anonymous
    # class, and an event whose emitter is unnamed cannot be grouped by it.
    def emit(name, level: :info, exception: nil, handled: true, **attrs)
      Telemetry.adapter.emit(
        name, level:, exception:, handled:,
        source: telemetry_source, **subject_for(attrs), **Journey.root_for(attrs), **attrs
      )
    end

    # An emit that cannot stop the work it reports. These are
    # direct calls from inside a running stage, after a provider has billed the
    # call: a telemetry adapter that raises on one would take the stage down
    # with it, and the retry would pay for the same answer twice. The event is
    # given up and counted; the stage carries on.
    #
    # Also for an emit that reports a fault from inside its own rescue: a sink
    # that raises there replaces the fault being reported.
    #
    # Only for an emit about work already done, a boundary decision already
    # made, or a fault already caught. An emit whose failure costs nothing but the event belongs on the
    # listener layer, where `Journey::QuarantinedListener` already isolates it.
    # `Quarantinable` rather than `StandardError`, for the same reason
    # `QuarantinedListener` draws the line there: an adapter is host code, and
    # what host code raises includes `ScriptError`s — a `NotImplementedError`
    # from its own abstract, a failed autoload — which a `StandardError` rescue
    # would let through to stop the stage.
    def safe_emit(name, **attrs)
      attrs.merge!(yield) if block_given?
      emit(name, **attrs)
    rescue Journey::Quarantinable => failure
      report_dropped_event(name, failure)
    end

    # Counted through telemetry and handed to the reporter, because the
    # adapter that just raised is the one the count goes through too: where it
    # is broken for every event, the report is the only signal left. By class
    # alone: a failing adapter's message can quote the attributes it was given.
    def report_dropped_event(name, failure)
      count_dropped_event(name, failure)
      Telemetry.error_reporter.call(Journey.unquoted(failure), event: name)
    rescue Journey::Quarantinable
      nil
    end

    def count_dropped_event(name, failure)
      emit("telemetry.event_dropped", level: :error, handled: true,
           event: name, error_class: Journey.class_label(failure.class))
    rescue Journey::Quarantinable
      nil
    end

    def trace(name, **attrs, &)
      Telemetry.adapter.trace(name, source: telemetry_source, **subject_for(attrs),
                                 **Journey.root_for(attrs), **attrs, &)
    end

    def start_span(name, **attrs)
      Telemetry.adapter.start_span(name, source: telemetry_source, **subject_for(attrs),
                                        **Journey.root_for(attrs), **attrs)
    end

    def telemetry_source = Journey.class_label(self.class)

    # A caller naming another run names it whole. Merging key by key would keep
    # our own row id beside their class and invent a run that does not exist —
    # and a join landing on the wrong row is worse than one landing nowhere.
    def subject_for(attrs) = attrs.key?(:journey) ? {} : telemetry_subject

    # What the event is about, for an emitter that is also its own subject. A
    # journey answers with its run's join key, so a run's domain events land in
    # the same trail as the machinery's.
    def telemetry_subject = {}
  end
end
