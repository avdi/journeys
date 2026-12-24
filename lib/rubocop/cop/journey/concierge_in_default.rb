# frozen_string_literal: true

require_relative "default_blocks"

module RuboCop
  module Cop
    module Journey
      # Reports framework machinery read inside a need's or companion's
      # default: the receiverless `journey_concierge`, or `Journey.clock` or
      # `Journey.now` however it is qualified (ADR-0040). A default holds the
      # code a non-journey implementation would have written; the concierge
      # schedules waits and is not the domain's clock, and `Journey.clock` is
      # the framework's own clock, which its stamps read.
      #
      # A stage body is not this cop's business: `Journey/ImplicitWorld`
      # reports `Journey.clock` and `Journey.now` there, and
      # `journey_concierge` in a stage is the framework's own use. Only a
      # journey class declares need and companion blocks, so no journey-class
      # detection is needed.
      #
      # @example
      #   # bad
      #   need(:time_stamped_at) { journey_concierge.now }
      #
      #   # good
      #   need(:time_stamped_at) { Time.current }
      class ConciergeInDefault < Base
        MSG = "`%<read>s` is framework machinery in a default. A default " \
              "holds what non-journey code would write: Time.current."

        def_node_matcher :framework_read?, <<~PATTERN
          {
            (send nil? :journey_concierge)
            (send (const {nil? cbase (const {nil? cbase} :Journeys)} :Journey) {:clock :now})
          }
        PATTERN

        def on_send(node)
          return unless framework_read?(node) && DefaultBlocks.new(node).default?

          add_offense(node, message: MSG % { read: node.source })
        end
      end
    end
  end
end
