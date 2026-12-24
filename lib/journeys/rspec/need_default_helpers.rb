# frozen_string_literal: true

# Proves one need's default by itself: runs it on a journey as the journey
# would, with nothing provided. A default reads the world, so this belongs in
# a non-journey group; a journey example refuses it (JourneyExampleRefusals).
module NeedDefaultHelpers
  def need_default(journey, name, *instance) = journey.journey_default_for(name, *instance)
end

RSpec.configure do |config|
  config.include NeedDefaultHelpers
end
