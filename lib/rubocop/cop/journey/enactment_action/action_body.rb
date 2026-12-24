# frozen_string_literal: true

require_relative "rules"

module RuboCop
  module Cop
    module Journey
      class EnactmentAction < Base
        # One action's body, and every place in it that breaks an action
        # rule. A nested `def`, `class` or `module` is another body, so the
        # search stops there.
        class ActionBody
          # One place in the body that breaks an action rule.
          Hit = Data.define(:category, :range, :message)

          OTHER_BODIES = %i[def defs class module sclass].freeze

          def initialize(body, max_statements:)
            @body = body
            @statements = Rules::Statements.new(max_statements)
          end

          def hits = [hit(@statements, @statements.find_in(@body)), *nodes.flat_map { hits_at(_1) }].compact

          private

          def nodes(node = @body, found = [])
            found << node
            node.each_child_node do |child|
              nodes(child, found) unless OTHER_BODIES.include?(child.type)
            end
            found
          end

          def hits_at(node) = Rules::NODE_RULES.filter_map { hit(_1, _1.find(node)) }

          def hit(rule, found)
            return unless found

            Hit.new(category: rule.category, range: found.range,
                    message: rule.message % { label: found.label })
          end
        end
      end
    end
  end
end
