# frozen_string_literal: true

module RuboCop
  module Cop
    module Journey
      # The defaults a node sits in: the body of a block given to a
      # receiverless `need` or `need_fresh`, or to a receiverless
      # `companion`, or of a def given to `need` (`need def clock! = Time`,
      # the def being the default). The arguments given to the macro are not part of its
      # default. `within` bounds the search at an enclosing node, such as
      # the journey class; without it every ancestor counts.
      class DefaultBlocks
        extend NodePattern::Macros

        def_node_matcher :need_block?,
                         "(any_block (send nil? {:need :need_fresh} ...) ...)"
        def_node_matcher :companion_block?,
                         "(any_block (send nil? :companion ...) ...)"

        def initialize(node, within: nil)
          @node = node
          @within = within
        end

        def_node_matcher :need_def?, "(def _ ...)"
        def_node_matcher :need_declaration?, "(send nil? :need ...)"

        def need_default? = holders.any? { need_block?(_1) } || in_need_def?

        def companion_default? = holders.any? { companion_block?(_1) }

        def default? = need_default? || companion_default?

        # The nearest companion block whose body holds the node, or nil.
        def companion_block = holders.find { companion_block?(_1) }

        # The blocks whose body holds the node, nearest first.
        def body_blocks = holders

        # The node and its ancestors, nearest first, up to the bound.
        def lineage = [@node, *@node.each_ancestor.take_while { !_1.equal?(@within) }]

        private

        def in_need_def? = lineage.any? { need_def?(_1) && need_declaration?(_1.parent) }

        def holders
          @holders ||= lineage.each_cons(2).filter_map {|inner, outer|
            outer if outer.any_block_type? && outer.body.equal?(inner)
          }
        end
      end
    end
  end
end
