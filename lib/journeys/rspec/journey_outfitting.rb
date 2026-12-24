# frozen_string_literal: true

# Kits out the ambient outfit for the rest of an example or scenario, or for a
# block. RSpec (`spec/rails_helper.rb`) and Cucumber
# (`features/support/journey_outfitting.rb`) run every example or scenario
# inside `JourneyOutfitting.scoped`, so what these write cannot leak into the
# next. `outfit_with` derives from whatever is in effect rather than
# manufacturing a fresh outfit, which is the same rule the framework holds
# production code to; the last call wins.
#
# The outfit is fiber-local: it reaches the app only when the request runs in
# the caller's fiber, as it does under `rack_test` and in request specs. A
# server thread, such as a JavaScript driver's, sees only what was in effect
# when it was started.
module JourneyOutfitting
  # Saved and handed to a queue whose job never runs: the journey waits in
  # flight for someone to drive it.
  PARKED = ->(_journey) { }

  # The scope each example or scenario runs in.
  def self.scoped(&) = Journeys::Journey.outfitted(Journeys::Journey.ambient_outfit, &)

  delegate :ambient_outfit, to: :"Journeys::Journey"

  def outfit_with(**changes)
    Journeys::Journey.ambient_outfit = ambient_outfit.with(**changes)
  end

  def ambient_listener(listener)
    outfit_with(listeners: ambient_outfit.listeners + [listener])
  end

  def parked_launch = outfit_with(launch_strategy: PARKED)

  # A queue that refuses the enqueue: the journey is saved, then abandoned.
  def refusing_launch = outfit_with(launch_strategy: refusing_strategy)

  # Driven to its end before the launch returns.
  def inline_launch = outfit_with(launch_strategy: inline_strategy)

  # The same three for the block alone, leaving the outfit as it was after.
  def parking_launches(&) = launching_with(PARKED, &)
  def refusing_launches(&) = launching_with(refusing_strategy, &)
  def inline_launches(&) = launching_with(inline_strategy, &)

  private

  def launching_with(strategy, &)
    Journeys::Journey.outfitted(ambient_outfit.with(launch_strategy: strategy), &)
  end

  def refusing_strategy = ->(journey) { raise Journeys::Journey::LaunchRefused.for(journey) }
  def inline_strategy = Journeys::InlineLaunchStrategy.new
end
