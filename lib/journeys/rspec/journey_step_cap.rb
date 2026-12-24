# frozen_string_literal: true

# The step cap (ADR-0019): you cannot stop an author writing an infinite stage loop; you can
# stop a test hanging on one. Every `type: :journey` example drives under the `:strict`
# diagnostic posture, which carries a listener counting stage attempts across
# the whole tree — it sits in the ambient scope, so children count too — and
# past the cap the run raises `StepCapExceeded` holding the tail of the log.
#
# `step_cap` raises or lowers it for one example: a legitimately long walk says
# so for itself, and so does an example whose whole point is the loop. It finds
# the listener already watching rather than installing another, because two
# listeners race rather than replace — both count, and the lower cap decides.
module JourneyStepCap
  def journey_step_cap_listener
    ambient_outfit.listeners
      .grep(Journeys::Journey::StepCapListener).last or
      raise "no step-cap listener is watching; the `:strict` posture carries " \
            "one, and `step_cap` is for `type: :journey` examples"
  end

  def step_cap(cap) = journey_step_cap_listener.cap = cap
end

RSpec.configure do |config|
  config.include JourneyStepCap, type: :journey
end
