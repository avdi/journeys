module TelemetryHearing
  Emitted = Data.define(:name, :level, :attributes)

  class Recorder
    attr_reader :emitted

    def initialize = @emitted = []

    def emit(name, level: :info, exception: nil, handled: true, **attributes)
      @emitted << Emitted.new(name:, level:, attributes:)
    end
  end

  def hearing_telemetry(recorder = Recorder.new)
    standing = Journeys::Telemetry.adapter
    Journeys::Telemetry.adapter_source = -> { recorder }
    yield
    recorder.emitted
  ensure
    Journeys::Telemetry.adapter_source = -> { standing }
  end
end

RSpec.configure { |config| config.include TelemetryHearing }
