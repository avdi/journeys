# frozen_string_literal: true

require_relative "../default_blocks"

module RuboCop
  module Cop
    module Journey
      class ImplicitWorld < Base
        # Where inside its journey a telltale sits, and whether that place
        # exempts its category. The cop's class doc states each location and
        # why, the companion clock handover with its limits included.
        class ExemptLocations
          extend NodePattern::Macros

          EXEMPT_CATEGORIES = {
            need_default:       %w[Globals Time Randomness],
            companion_default:  Settings::CATEGORIES - %w[Time],
            clock_handover:     %w[Time],
            constructor:        %w[Globals],
            load_time_constant: %w[Files]
          }.freeze
          LOAD_TIME_BARRIERS = %i[block numblock itblock def defs].freeze

          def_node_matcher :initializer?, "(def :initialize ...)"

          # A lambda or proc written in place, with any parameter form:
          # `-> {}` and `lambda {}`, which parse alike, `proc {}` and
          # `Proc.new {}`.
          def_node_matcher :callable_literal?, <<~PATTERN
            (any_block {(send nil? {:lambda :proc}) (send (const {nil? cbase} :Proc) :new)} ...)
          PATTERN

          def initialize(node, owner)
            @node = node
            @defaults = DefaultBlocks.new(node, within: owner)
          end

          def exempt?(telltale)
            EXEMPT_CATEGORIES.any? do |location, categories|
              categories.include?(telltale.category) && locations.fetch(location)
            end
          end

          private

          def locations
            @locations ||= {
              need_default: @defaults.need_default?,
              companion_default: @defaults.companion_default?,
              clock_handover: clock_handover?,
              constructor: enclosing.any? { initializer?(_1) },
              load_time_constant: load_time_constant?
            }
          end

          # Whether the node sits in a lambda or proc literal that its
          # companion's default hands to a call.
          def clock_handover?
            @defaults.companion_default? && handed_literal_within?(@defaults.companion_block)
          end

          # Only literals inside the companion's own block count, so a
          # literal enclosing the companion hands it nothing.
          def handed_literal_within?(companion)
            enclosing.take_while { !_1.equal?(companion) }
              .any? { callable_literal?(_1) && handed_to_a_call?(_1) }
          end

          # Handed directly as an argument, or as the value of a keyword
          # argument written without braces.
          def handed_to_a_call?(literal)
            argument = keyword_value?(literal) ? literal.parent.parent : literal
            call = argument.parent
            call&.call_type? && call.arguments.any? { _1.equal?(argument) }
          end

          def keyword_value?(literal)
            pair = literal.parent
            pair&.pair_type? && pair.value.equal?(literal) && !pair.parent.braces?
          end

          def load_time_constant?
            @node.each_ancestor
              .take_while { LOAD_TIME_BARRIERS.none?(_1.type) }
              .any?(&:casgn_type?)
          end

          def enclosing = @defaults.lineage.drop(1)
        end
      end
    end
  end
end
