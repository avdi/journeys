# frozen_string_literal: true

module RuboCop
  module Cop
    module Journey
      # Reports an assignment to `Journey.clock` in a spec that nothing
      # restores (ADR-0040 §6). `clock=` sets the process-wide seed, so an
      # unrestored assignment reaches every later example in the process,
      # whatever its type. Inside a journey example it does not even reach
      # that example: the bench's binding outranks the seed.
      #
      # An assignment is restored, and not reported, when either holds:
      #
      # - it sits inside a body whose `ensure` reassigns `Journey.clock` from a
      #   local that body captured from `Journey.process_clock`; that
      #   reassignment is itself restored;
      # - an enclosing example group declares an `around` hook that captures
      #   `Journey.process_clock` into a local and reassigns `Journey.clock`
      #   from it.
      #
      # Limits: it reads one file, lexically. A restore made by a helper, or
      # through anything but a local captured in the same body, is invisible
      # to it.
      #
      # @example
      #   # bad
      #   it "stamps from the seed" do
      #     Journey.clock = -> { t }
      #   end
      #
      #   # good
      #   around do |example|
      #     seeded = Journey.process_clock
      #     example.run
      #   ensure
      #     Journey.clock = seeded
      #   end
      #
      #   it "stamps from the seed" do
      #     Journey.clock = -> { t }
      #   end
      class ProcessClockAssignmentInSpec < Base
        MSG = "`%<call>s` sets the process-wide clock, which every later example " \
              "in the process reads. Restore it from `Journey.process_clock` in an " \
              "`around` hook or an `ensure`, or move a journey example's clock with " \
              "`elapse` (ADR-0040 §6)."

        JOURNEY = "(const {nil? cbase (const {nil? cbase} :Journeys)} :Journey)"

        def_node_matcher :clock_assignment?, "(send #{JOURNEY} :clock= _)"
        def_node_matcher :restoring_assignment, "(send #{JOURNEY} :clock= (lvar $_))"
        def_node_matcher :process_clock_capture, "(lvasgn $_ (send #{JOURNEY} :process_clock))"
        def_node_matcher :around_hook?, "(any_block (send nil? :around ...) ...)"

        def on_send(node)
          return unless clock_assignment?(node)
          return if restored?(node)

          add_offense(node, message: MSG % { call: "#{node.receiver.source}.clock=" })
        end

        private

        def restored?(node)
          node.each_ancestor(:ensure).any? { restoring_ensure?(_1) } ||
            node.each_ancestor(:any_block).any? { declares_restoring_around?(_1) }
        end

        def restoring_ensure?(ensure_node)
          restores?(captures_in: enclosing_body(ensure_node), restores_in: ensure_node.branch)
        end

        def enclosing_body(node) = node.each_ancestor(:def, :defs, :any_block).first || node

        def declares_restoring_around?(group) = statements(group.body).any? { restoring_around?(_1) }

        def restoring_around?(node) = around_hook?(node) && restores_own_capture?(node.body)

        def restores_own_capture?(body) = restores?(captures_in: body, restores_in: body)

        def restores?(captures_in:, restores_in:)
          captured_names(captures_in).intersect?(restored_names(restores_in))
        end

        def captured_names(node) = nodes_in(node, :lvasgn).filter_map { process_clock_capture(_1) }

        def restored_names(node) = nodes_in(node, :send).filter_map { restoring_assignment(_1) }

        def nodes_in(node, type) = node ? node.each_node(type).to_a : []

        def statements(body) = body&.begin_type? ? body.children : [body].compact
      end
    end
  end
end
