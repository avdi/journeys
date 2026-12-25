class Smallpress::RetryOnGuide
  include Smallpress::Journeying

  attr_reader :journey_guided

  def initialize(make_child, reason:, times:)
    @make_child = make_child
    @reason = reason
    @times = times
    @attempts = 0
  end

  private

  stage def attempt
    @attempts += 1
    excurse(@journey_guided = @make_child.call)
  rescue ChildFailed => failure
    raise unless failure.reason == @reason && @attempts <= @times

    stage :attempt
  end
end
