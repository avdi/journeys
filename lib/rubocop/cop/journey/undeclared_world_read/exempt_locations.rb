# frozen_string_literal: true

require_relative "../default_blocks"

module RuboCop
  module Cop
    module Journey
      class UndeclaredWorldRead < Base
        # Where inside its journey a read sits, and whether that place
        # exempts it. The cop's class doc states each location and why.
        class ExemptLocations
          extend NodePattern::Macros

          HANDOVERS = %i[enact excurse].freeze

          def_node_matcher :handover_block?, "(any_block (send nil? {:enact :transact :excurse} ...) ...)"
          def_node_matcher :action_declaration?, "(send nil? {:enact :transact} ...)"
          def_node_matcher :declared_action, "(send nil? {:enact :transact} {(def $_ ...) (sym $_)} ...)"

          def initialize(node, owner, _receivers)
            @node = node
            @owner = owner
            @blocks = DefaultBlocks.new(node, within: owner)
          end

          def exempt?
            outside_a_method? || @blocks.default? || in_handover_body? || handed_straight?
          end

          private

          def outside_a_method? = @blocks.lineage.none?(&:any_def_type?)

          def in_handover_body?
            @blocks.body_blocks.any? { handover_block?(_1) } || in_action_def?
          end

          def in_action_def?
            @blocks.lineage.any? { _1.any_def_type? && action_declaration?(_1.parent) }
          end

          # The read, or a chain it starts, given as an argument or keyword
          # value to a handover.
          def handed_straight?
            argument = keyword_hash(chain_end(@node))
            call = argument.parent
            call&.call_type? && handover?(call) && call.arguments.any? { _1.equal?(argument) }
          end

          def chain_end(node)
            outer = node.parent
            outer&.call_type? && outer.receiver.equal?(node) ? chain_end(outer) : node
          end

          def keyword_hash(node)
            pair = node.parent
            pair&.pair_type? && pair.value.equal?(node) ? pair.parent : node
          end

          # :reek:FeatureEnvy — a handover is a fact about the call alone.
          # :reek:NilCheck — a handover is written without a receiver.
          def handover?(call)
            call.receiver.nil? && (HANDOVERS | declared_actions).include?(call.method_name)
          end

          def declared_actions
            @declared_actions ||= @owner.each_descendant(:send).filter_map { declared_action(_1) }
          end
        end
      end
    end
  end
end
