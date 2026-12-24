# frozen_string_literal: true

module RuboCop
  module Cop
    module Journey
      class ImplicitWorld < Base
        # Decides which classes are journeys. A node belongs to its nearest
        # enclosing class or module, which is a journey when its own body
        # includes a journey module, or when it inherits from a journey
        # superclass. Both are matched on the constant's last segment.
        class JourneyClasses
          extend NodePattern::Macros

          def_node_matcher :journey_include?, <<~PATTERN
            (send nil? :include <(const _ #journey_module?) ...>)
          PATTERN

          def_node_matcher :journey_subclass?, <<~PATTERN
            (class _ (const _ #journey_superclass?) _)
          PATTERN

          def initialize(settings)
            @modules = settings.journey_modules
            @superclasses = settings.journey_superclasses
            @journeys = {}.compare_by_identity
          end

          # The journey class a node belongs to, or nil when its nearest
          # enclosing class or module is not a journey.
          def journey_of(node)
            owner = node.each_ancestor(:class, :module).first
            owner if owner && journey?(owner)
          end

          # Whether a class or module node is a journey, decided from the node
          # itself, so a journey with an empty body is decided too.
          def journey?(owner)
            @journeys.fetch(owner) { @journeys[owner] = journey_class?(owner) }
          end

          # The statements written directly in a class or module body.
          def direct_statements(owner)
            body = owner.body
            body&.begin_type? ? body.children : [body].compact
          end

          private

          def journey_class?(owner)
            included = direct_statements(owner).any? { journey_include?(_1) }
            included || journey_subclass?(owner)
          end

          def journey_module?(name) = @modules.include?(name.to_s)
          def journey_superclass?(name) = @superclasses.include?(name.to_s)
        end
      end
    end
  end
end
