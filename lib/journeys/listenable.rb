# frozen_string_literal: true

module Journeys
  module Journey
    # A journey's listener surface (ADR-0011): callables notified
    # `listener.call(event, journey, **payload)` at the boundary and resolution
    # moments `journey_notify` fires from (`journey_do_stage`,
    # `journey_resolve_need`, `enact`, `journey_convey_excursion`).
    #
    # What a host touches lives here — the journey's own listener list, and the
    # two scopes the journey does not own: the outfit's ambient set and one
    # drive's `listeners:` kwarg. Who gets called, in what order, and what
    # happens when one of them raises is the `Audience`'s (ADR-0025).
    module Listenable
      def journey_audience = @journey_audience ||= Audience.new(journey: self)

      def journey_listeners = journey_audience.own

      # Public machinery on the `journey_do_stage` precedent — namespaced,
      # alias-free, not journey-author API: the machinery's own collaborators
      # (notably `Excursion`, which notifies around a child) fire events too.
      def journey_notify(event, **payload)
        journey_audience.notify(event, payload,
                                ambient:   journey_outfit.listeners,
                                per_drive: @journey_drive_listeners)
      end

      # Whether a listener in any of the three scopes watches what each action
      # writes (ADR-0041); `Audience#watching_actions?` says how one opts in.
      def journey_watching_actions?
        journey_audience.watching_actions?(ambient: journey_outfit.listeners,
                                           per_drive: @journey_drive_listeners)
      end
    end
  end
end
