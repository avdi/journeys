# frozen_string_literal: true

module RuboCop
  module Cop
    module Journey
      # Whether a node sits, lexically, inside a journey example: under any
      # example group or example whose own metadata carries `type: :journey`,
      # however far out. Every enclosing block counts, not only the nearest,
      # so a plain `it` under a journey `describe` is a journey example. Only
      # example-group and example methods make a group; `create(:x, type:
      # :journey) do` does not, and neither does a bare `:journey` symbol.
      class JourneyExampleScope
        extend NodePattern::Macros

        GROUP_METHODS = %i[
          describe context feature example_group shared_examples shared_examples_for shared_context
          it specify example scenario its
          fdescribe fcontext ffeature fit fspecify fexample fscenario
          xdescribe xcontext xfeature xit xspecify xexample xscenario
        ].to_set.freeze

        def_node_matcher :journey_metadata?,
                         "(send _ _ ... (hash <(pair (sym :type) (sym :journey)) ...>))"

        def initialize(node) = @node = node

        def inside? = @node.each_ancestor(:any_block).any? { journey_group?(_1.send_node) }

        private

        def journey_group?(send_node)
          GROUP_METHODS.include?(send_node.method_name) &&
            journey_metadata?(send_node)
        end
      end
    end
  end
end
