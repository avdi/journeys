# frozen_string_literal: true

# What a journey example never does, refused at the call: run a default on
# the world, since a scout starts isolated (ADR-0030), or move the process
# clock, since the example owns its own (ADR-0040 §6). Prepended, so it sits
# ahead of the example group class and every helper module included into it,
# TimeHelpers among them. The application's wrappers over the travel helpers
# (written_at, touched_at) reach travel_to, and are refused there. A prepend
# reaches a group carrying `type: :journey`, not an example that alone
# carries it; Journey/TravelInJourneyExample covers that one.
module JourneyExampleRefusals
  WORLD_DEFAULT = "need_default runs %<need>s's default on the world; prove a default in a non-journey group"
  # Journey/TravelInJourneyExample says the same words, which a spec pins.
  PROCESS_TIME = "`%<helper>s` moves the process clock, which is not a journey example's to move. " \
                 "State the time with `provide`, or move the example's clock with `elapse`; " \
                 "a claim about process time belongs in a non-journey group (ADR-0040 §6)."

  def need_default(_journey, name, *) = refuse_in_journey_example(WORLD_DEFAULT, need: name.inspect)
  def travel_to(...) = refuse_in_journey_example(PROCESS_TIME, helper: __method__)
  def travel(...) = refuse_in_journey_example(PROCESS_TIME, helper: __method__)
  def freeze_time(...) = refuse_in_journey_example(PROCESS_TIME, helper: __method__)

  private

  def refuse_in_journey_example(message, **tokens) = raise(ArgumentError, message % tokens)
end

RSpec.configure {|config| config.prepend JourneyExampleRefusals, type: :journey }
