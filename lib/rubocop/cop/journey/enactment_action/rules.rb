# frozen_string_literal: true

module RuboCop
  module Cop
    module Journey
      class EnactmentAction < Base
        # The action rules, one per category. Each names its category and its
        # message, and finds where it is broken: the range to report and the
        # label its message quotes. The cop's class doc states each rule and
        # its limits.
        module Rules
          # Where a rule is broken.
          Found = Data.define(:range, :label)

          # A rule read node by node: `find` answers a Found for a node that
          # breaks it, or nil.
          class Rule
            extend NodePattern::Macros

            def self.category = name.split("::").last

            def category = self.class.category
            def message = self.class::MESSAGE

            private

            def whole(node) = Found.new(range: node.source_range, label: node.source)

            def selector(call) = Found.new(range: call.loc.selector, label: call.method_name)

            def keyword(node)
              keyword = node.loc.keyword
              Found.new(range: keyword, label: keyword.source)
            end

            # An assignment's left-hand side, up to its `=`. A target of a
            # multiple assignment has no `=` of its own, so it is all target.
            def assigned(setter)
              operator = setter.loc.operator or return whole(setter)
              trimmed(setter.source_range.with(end_pos: operator.begin_pos))
            end

            # :reek:FeatureEnvy — a range is trimmed by reading its own source.
            def trimmed(range)
              label = range.source.rstrip
              Found.new(range: range.resize(label.size), label:)
            end
          end

          # A variable written, a collection mutator called on an instance
          # variable, an assignment through an instance variable or `self`, or
          # a write to the run's own row. The mutators are those a
          # collaborator rarely answers, so `@repository.store(item)` stays a
          # handover; `delete`, `clear` and `update` on a collection go unread.
          class StateWrites < Rule
            MESSAGE =
              "StateWrites: an action wrote `%<label>s`: a result the journey " \
              "reads is a need, or a transact if repeating the effect would be " \
              "harmful."
            IVAR_MUTATORS = Set[
              :<<, :push, :append, :prepend, :unshift, :concat, :insert, :merge!
            ].freeze
            RUN_WRITES = Set[
              :update, :update!, :update_column, :update_columns, :increment!,
              :decrement!, :toggle!, :touch, :save, :save!
            ].freeze

            def_node_matcher :variable_write, "({ivasgn cvasgn} $_ ...)"
            def_node_matcher :written_target, <<~PATTERN
              {
                ({op_asgn or_asgn and_asgn} $(call {ivar self} ...) ...)
                (call $ivar %IVAR_MUTATORS ...)
              }
            PATTERN
            def_node_matcher :setter, "$[(send {ivar self} ...) assignment_method?]"
            def_node_matcher :run_write, "$(send {nil? self} %RUN_WRITES ...)"

            def find(node)
              variable_write(node) { return Found.new(range: node.loc.name, label: _1) }
              written_target(node) { return whole(_1) }
              setter(node) { return assigned(_1) }
              run_write(node) { selector(_1) }
            end
          end

          # A call the journey makes on itself, named in the subclass's
          # `NAMES`.
          class OwnCall < Rule
            def_node_matcher :own_call, "(send {nil? self} $_ ...)"

            def find(node)
              own_call(node) { return selector(node) if self.class::NAMES.include?(_1) }
            end
          end

          # `emit` or `safe_emit` on the journey.
          class Emits < OwnCall
            NAMES = Set[:emit, :safe_emit].freeze
            MESSAGE =
              "Emits: `%<label>s` in an action. An emit about the result " \
              "belongs in the stage, which reads the result as a need or a " \
              "transact; one about the handover is a listener on " \
              "`:effect_enacted`."
          end

          # `fail!` or `abandon!` on the journey.
          class RunEndings < OwnCall
            NAMES = Set[:fail!, :abandon!].freeze
            MESSAGE =
              "RunEndings: `%<label>s` in an action. Only a stage decides how " \
              "the run ends."
          end

          # A block given to an iterator, or a loop keyword. The iterators are
          # the common ones, not every method that takes a block.
          class Loops < Rule
            MESSAGE =
              "Loops: `%<label>s` loops in an action. A loop over effects lives " \
              "in a stage, which hands each item to a one-line enactment, or " \
              "one call hands the whole set over in one round trip."
            ITERATORS = Set[
              :each, :each_with_index, :each_with_object, :each_slice,
              :each_cons, :each_key, :each_value, :each_pair, :map, :flat_map,
              :filter_map, :collect, :sum, :inject, :reduce, :select, :filter,
              :reject, :times, :upto, :downto, :step, :find_each,
              :find_in_batches, :in_batches, :loop
            ].freeze

            def_node_matcher :iteration, "(any_block $(call _ %ITERATORS ...) ...)"
            def_node_matcher :loop_keyword?, "({while until while_post until_post for} ...)"

            def find(node)
              iteration(node) { return selector(_1) }
              keyword(node) if loop_keyword?(node)
            end
          end

          # A `rescue` clause, modifier included.
          class Rescues < Rule
            MESSAGE =
              "Rescues: `%<label>s` in an action. A failure raises out of the " \
              "handover, which then records nothing, for the stage to rescue " \
              "or `fail_on` to classify."

            def find(node) = (keyword(node) if node.resbody_type?)
          end

          # A body of more statements than the limit, read through a
          # `begin … end`, a `rescue` and an `ensure` to the statements they
          # hold. Found once per body, on the first statement past the limit.
          class Statements < Rule
            MESSAGE =
              "Statements: an action is one handover, in at most %<label>s; " \
              "this one has more. A stage that does more is a `stage def` " \
              "calling an `enact def`, and argument shaping belongs in the " \
              "docket's `payload:`."

            def_node_matcher :wrapped, "({rescue ensure} $_ ...)"
            def_node_matcher :block_statements, "({begin kwbegin} $...)"

            def initialize(max_statements)
              super()
              @max_statements = max_statements
            end

            def find_in(body)
              first_extra = statements_of(body)[@max_statements] or return
              Found.new(range: first_extra.source_range, label: limit)
            end

            private

            def statements_of(node)
              return [] unless node

              wrapped(node) { return statements_of(_1) }
              block_statements(node) { return _1.one? ? statements_of(_1.first) : _1 }
              [node]
            end

            def limit = @max_statements == 1 ? "1 statement" : "#{@max_statements} statements"
          end

          NODE_RULE_CLASSES = [StateWrites, Emits, Loops, Rescues, RunEndings].freeze
          NODE_RULES = NODE_RULE_CLASSES.map(&:new).freeze
          CATEGORIES = [*NODE_RULE_CLASSES, Statements].map(&:category).freeze
        end
      end
    end
  end
end
