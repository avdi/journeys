# frozen_string_literal: true

require_relative "journey_example_scope"

module RuboCop
  module Cop
    module Journey
      # Reports a journey example that moves the process clock, or rebinds
      # the framework's (ADR-0040 §6). A journey example owns one clock, the
      # spec's, and moves it with `elapse`.
      #
      # It flags a call, on no receiver or `self`, to Rails' `travel_to`,
      # `travel` or `freeze_time`, or to an application's wrapper over them
      # listed under `MovingHelpers`; and `Journey.clocked`, which layers a
      # clock over the one the bench binds, so `elapse` no longer moves the
      # framework's stamps. Either is flagged anywhere under an example group
      # or example whose metadata carries `type: :journey`, whatever else that
      # metadata says. There is no exemption.
      #
      # Limits: it reads one file, lexically. A `shared_examples` defined in
      # another file, and a group whose metadata a helper or a splat supplies,
      # are invisible to it. The bench's runtime refusal covers the travel
      # helpers there; nothing covers `Journey.clocked` there.
      #
      # @example
      #   # bad
      #   RSpec.describe Poll, type: :journey do
      #     it "wakes" do
      #       travel_to(t) { traverse }
      #     end
      #   end
      #
      #   # good
      #   RSpec.describe Poll, type: :journey do
      #     it "wakes" do
      #       elapse(to: t)
      #       traverse
      #     end
      #   end
      class TravelInJourneyExample < Base
        TRAVEL_HELPERS = %i[travel_to travel freeze_time].freeze

        # The bench's runtime refusal says the same words, which a spec pins.
        MSG = "`%<helper>s` moves the process clock, which is not a journey " \
              "example's to move. State the time with `provide`, or move the " \
              "example's clock with `elapse`; a claim about process time " \
              "belongs in a non-journey group (ADR-0040 §6)."
        MSG_CLOCKED = "`%<call>s` layers a clock over the one the bench " \
                      "binds, so `elapse` no longer moves the framework's " \
                      "stamps. Move the example's clock with `elapse`, or " \
                      "prove `clocked` in a non-journey group."

        def_node_matcher :own_send_name, "(send {nil? self} $_ ...)"

        def_node_matcher :clocked_call?, <<~PATTERN
          (send (const {nil? cbase (const {nil? cbase} :Journeys)} :Journey) :clocked ...)
        PATTERN

        def on_send(node)
          message = offense_message(node)
          add_offense(node, message:) if message && JourneyExampleScope.new(node).inside?
        end

        private

        def offense_message(node) = travel_message(node) || clocked_message(node)

        def travel_message(node)
          name = own_send_name(node)
          MSG % { helper: name } if moving_helpers.include?(name)
        end

        def clocked_message(node)
          MSG_CLOCKED % { call: "#{node.receiver.source}.clocked" } if clocked_call?(node)
        end

        def moving_helpers
          @moving_helpers ||= TRAVEL_HELPERS | Array(cop_config["MovingHelpers"]).map(&:to_sym)
        end
      end
    end
  end
end
