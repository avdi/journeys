class LogTelemetry
  def initialize(logger) = @logger = logger

  def emit(name, level: :info, exception: nil, handled: true, **attributes)
    @logger.public_send(level, [ name, *attributes.compact.map { |key, value| "#{key}=#{value}" }, exception&.class ].compact.join(" "))
  end
end
