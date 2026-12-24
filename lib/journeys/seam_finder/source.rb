# frozen_string_literal: true

require "prism"

module Journeys
  module Journey
    module SeamFinder
      # A journey class's own source, as the seam finder reads it: the `def`
      # behind each method the class itself defines, the `docket` written
      # directly above an enactment's `def` (its payload lambda runs as part
      # of the enactment), and what the class declared.
      #
      # A stage or enactment the framework wraps is read from the bang method
      # it wraps (`record_deferred_artwork` from `record_deferred_artwork!`).
      # Methods a module contributes are not read: the finder sees the class
      # body, not its ancestors.
      class Source
        FRAMEWORK_DIR = ::File.expand_path("..", __dir__)
        private_constant :FRAMEWORK_DIR

        # :reek:ManualDispatch — only a durable journey declares fields.
        def initialize(journey_class)
          @journey_class = journey_class
          @declarations = journey_class.journey_declarations
          @fields = journey_class.respond_to?(:journey_fields) ? journey_class.journey_fields.keys : []
          @files = {}
        end

        # The `def` written for `name`, and the docket above it, if any.
        def nodes_for(name)
          location = own_location(name) || own_location(:"#{name}!")
          return [] unless location

          path, line = location
          file(path).at(line)
        end

        def own_method?(name) = own_location(name) ? !excursion?(name) : false

        def field?(name) = @fields.include?(name)

        def excursion?(name) = @declarations.excursions.key?(name)

        def declared?(name)
          [@declarations.needs, @declarations.companions, @declarations.enactments,
           @declarations.excursions].any? { _1.key?(name) } || name == :excurse
        end

        private

        def own_location(name)
          return unless defines?(name)

          method = @journey_class.instance_method(name)
          location = method.source_location
          location if method.owner == @journey_class && location && !location.first.start_with?(FRAMEWORK_DIR)
        end

        def defines?(name)
          @journey_class.method_defined?(name) || @journey_class.private_method_defined?(name)
        end

        def file(path) = @files[path] ||= ParsedFile.new(path)

        # One parsed file: each `def` by the line it starts on, with the
        # `docket` statement directly before it.
        class ParsedFile
          def initialize(path)
            @defs = {}
            index(Prism.parse_file(path).value)
          end

          def at(line) = @defs.fetch(line, [])

          private

          # :reek:FeatureEnvy — walking a tree is about the node walked.
          def index(node)
            if node.is_a?(Prism::StatementsNode) then index_statements(node.body)
            else node.compact_child_nodes.each { index(_1) }
            end
          end

          def index_statements(statements)
            docket = nil
            statements.each do |statement|
              definition = definition_in(statement)
              @defs[definition.location.start_line] = [definition, docket].compact if definition
              docket = docket?(statement) ? statement : nil
              index(statement)
            end
          end

          def docket?(statement) = statement.is_a?(Prism::CallNode) && statement.name == :docket

          # The `def` a statement is, or wraps (`stage def`, `stage enact def`).
          def definition_in(statement)
            case statement
            when Prism::DefNode then statement
            when Prism::CallNode then wrapped_definition(statement)
            end
          end

          def wrapped_definition(call)
            call.arguments&.arguments.to_a.filter_map { definition_in(_1) }.first
          end
        end
        private_constant :ParsedFile
      end
    end
  end
end
