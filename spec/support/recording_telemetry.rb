# frozen_string_literal: true

# The suite's telemetry adapter: keeps every event a journey emits, so
# `have_emitted` has something to read.
class RecordingTelemetry
  Event = Struct.new(:name, :level, :exception, :handled, :attributes)

  attr_reader :events

  def initialize = @events = []

  def emit(name, level: :info, exception: nil, handled: true, **attributes)
    @events << Event.new(name, level, exception, handled, attributes)
  end

  def trace(*, **) = yield(Journeys::Telemetry::NullAdapter::NullSpan.new)
  def start_span(*, **) = Journeys::Telemetry::NullAdapter::NullSpan.new
  def events_named(name) = events.select { _1.name == name }

  class << self
    attr_accessor :current
  end
end

Journeys::Telemetry.adapter_source = -> { RecordingTelemetry.current }
JourneyTestBenchSupport.before_each { RecordingTelemetry.current = RecordingTelemetry.new }
JourneyTestBenchSupport.telemetry_events(envelope: Journeys::Telemetry::ENVELOPE_KEYS) do |name|
  RecordingTelemetry.current.events_named(name)
end
RSpec.configure {|config| config.before { RecordingTelemetry.current = RecordingTelemetry.new } }
