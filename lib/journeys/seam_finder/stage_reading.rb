# frozen_string_literal: true

require "prism"

module Journeys
  module Journey
    module SeamFinder
      # What one stage reaches, read off its source and, transitively, off the
      # source of every method of the journey's own class it sends to `self`:
      # the instance variables it reads and writes, the fields it writes, the
      # stages it diverts to, the declared names it reaches, the calls it
      # hands `self` to, and the ways it ends the run.
      #
      # A `need(:@x) { … }` is a memo: it reads `@x` and writes it only when
      # unset, so its write is kept apart from a plain assignment's.
      #
      # :reek:TooManyMethods — one `visit_` per node kind a stage can reach.
      class StageReading < Prism::Visitor
        FACTS = %i[reads writes memo_writes field_writes diversions reached escapes endings dynamic].freeze

        Reach = Data.define(*FACTS) do
          def all_writes = writes | memo_writes
        end

        DYNAMIC_ACCESS = %i[instance_variable_get instance_variable_set send public_send __send__].freeze
        private_constant :DYNAMIC_ACCESS

        def self.of(source, stage) = new(source).tap { _1.read_stage(stage) }.reach

        def initialize(source)
          super()
          @source = source
          @facts = FACTS.index_with { Set.new }
          @followed = Set.new
        end

        def reach = Reach.new(**@facts.transform_values { _1.to_a.sort })

        def read_stage(stage) = follow(stage)

        def visit_instance_variable_read_node(node) = record(:reads, node.name)

        def visit_instance_variable_write_node(node)
          record(:writes, node.name)
          super
        end

        def visit_instance_variable_or_write_node(node) = read_and_write(node)
        def visit_instance_variable_operator_write_node(node) = read_and_write(node)
        def visit_instance_variable_and_write_node(node) = read_and_write(node)

        def visit_call_node(node)
          record(:escapes, SelfSend.callee(node)) if hands_self_over?(node)
          SelfSend.new(node).read_into(self) if SelfSend.self_send?(node)
          super
        end

        def record(fact, value) = @facts.fetch(fact) << value

        def memo(ivar)
          record(:reads, ivar)
          record(:memo_writes, ivar)
        end

        def read_declared_or_own(name)
          record(:reads, name) if @source.field?(name)
          record(:reached, name) if @source.declared?(name)
          follow(name) if @source.own_method?(name)
        end

        def field?(name) = @source.field?(name)

        private

        def read_and_write(node)
          ivar = node.name
          record(:reads, ivar)
          record(:writes, ivar)
          visit_child_nodes(node)
        end

        def follow(name)
          return unless @followed.add?(name)

          @source.nodes_for(name).each { _1.accept(self) }
        end

        def hands_self_over?(node) = SelfSend.arguments_of(node).any?(Prism::SelfNode)

        # One send to `self`, and what it says about the stage making it.
        class SelfSend
          FIELD_ASSIGNMENT = :journey_assign_fields
          ENDINGS = %i[fail!].freeze

          def self.self_send?(node) = [NilClass, Prism::SelfNode].include?(node.receiver.class)

          # The call as a reader would name it: `RunLedger.new`, `rethread`.
          def self.callee(node)
            receiver = node.receiver
            name = node.name
            constant = [Prism::ConstantReadNode, Prism::ConstantPathNode].include?(receiver.class)
            constant ? :"#{receiver.slice}.#{name}" : name
          end

          def self.arguments_of(node)
            node.arguments&.arguments.to_a.flat_map do |argument|
              argument.is_a?(Prism::KeywordHashNode) ? argument.elements.map(&:value) : [argument]
            end
          end

          def initialize(node)
            @name = node.name
            first = node.arguments&.arguments&.first
            @symbol = first.unescaped.to_sym if first.is_a?(Prism::SymbolNode)
          end

          # :reek:TooManyStatements — one branch per kind of send a stage makes.
          def read_into(reading)
            if memo? then reading.memo(@symbol)
            elsif diversion? then reading.record(:diversions, @symbol)
            elsif field_assignment?(reading) then reading.record(:field_writes, assigned_field)
            elsif @name == FIELD_ASSIGNMENT then reading.record(:field_writes, @name)
            elsif ENDINGS.include?(@name) then reading.record(:endings, @name)
            elsif DYNAMIC_ACCESS.include?(@name) then reading.record(:dynamic, @name)
            else reading.read_declared_or_own(@name)
            end
          end

          private

          def memo? = @name == :need && @symbol.to_s.start_with?("@")

          def diversion? = @name == :stage && @symbol

          def field_assignment?(reading) = @name.end_with?("=") && reading.field?(assigned_field)

          def assigned_field = @name.to_s.delete_suffix("=").to_sym
        end
        private_constant :SelfSend
      end
    end
  end
end
