# frozen_string_literal: true

module RuboCop
  module Cop
    module Journey
      class ImplicitWorld < Base
        # One entry of a telltale list, read into the form it is written in.
        # Each form answers whether a node is that telltale, and which part
        # of the node an offense marks.
        class Telltale
          extend NodePattern::Macros

          UNREADABLE =
            "Journey/ImplicitWorld: cannot read telltale `%<entry>s` in " \
            "%<category>s."

          attr_reader :category, :label

          def self.parse(entry, category)
            forms = FORMS_BY_CATEGORY.fetch(category, FORMS)
            forms.lazy.filter_map { _1.read(entry, category) }.first or
              raise Held::Unreadable, UNREADABLE % {entry:, category:}
          end

          def self.read(entry, category)
            match = self::ENTRY.match(entry) and new(entry, category, match)
          end

          def initialize(label, category, match)
            @label = label
            @category = category
            @match = match
          end

          def range(node) = node.source_range

          # Which of its category's messages resolves a hit: `:plain`, or for
          # a call, `:wait`, `:deadline` or `:row_stamp`.
          def variant = :plain

          # A telltale written as a method call: it matches a send of its
          # method, without arguments when written with `()`, and marks the
          # call up to the end of its selector.
          class MethodCall < Telltale
            # Keyed by the entry as written, not the method it names: a
            # configured `.sleep` or `Lock.timeout` is some other call. The
            # labels are `Settings::DEFAULT_TELLTALES` entries under Time.
            VARIANT_BY_LABEL = {
              "sleep" => :wait, "Kernel.sleep" => :wait,
              "Timeout.timeout" => :deadline
            }.freeze

            def variant = VARIANT_BY_LABEL.fetch(label, :plain)

            def match?(node)
              node.call_type? && method_matches?(node) &&
                arguments_allowed?(node) &&
                receiver_matches?(node.receiver)
            end

            def range(node)
              whole = node.source_range
              selector = node.loc.selector or return whole
              whole.with(end_pos: selector.end_pos)
            end

            private

            def method_matches?(node) = node.method?(@match[:method].to_sym)

            def arguments_allowed?(node) = !(@match[:bare] && node.arguments?)
          end

          # `.sample`: the method sent to any receiver.
          class AnyReceiver < MethodCall
            ENTRY = /\A\.(?<method>[a-z_]\w*[!?]?)(?<bare>\(\))?\z/

            def range(node) = node.loc.selector || node.source_range

            private

            def receiver_matches?(receiver) = !!receiver
          end

          # `.lodged_at` under `RowStamps`: a row's own timestamp, read on
          # any receiver, which is a Time telltale with a message of its own.
          # The built-in one is the framework's lodging; an application adds
          # its persistence layer's in `RowStamps`.
          class RowStamp < AnyReceiver
            BUILT_IN = [".lodged_at"].freeze

            def variant = :row_stamp
          end

          # `rand`: the method sent with no receiver.
          class Receiverless < MethodCall
            ENTRY = /\A(?<method>[a-z_]\w*[!?]?)(?<bare>\(\))?\z/

            private

            def receiver_matches?(receiver) = !receiver
          end

          # `Time.zone.now`, `Podhost.*`, `Fiber[]`: the method sent to
          # a receiver written as that constant and argument-free chain. `*`
          # stands for any method named in lower case: a capitalized one is
          # a conversion function, as `Integer()` is, and reads nothing.
          class Call < MethodCall
            ENTRY = /
              \A(?<receiver>[A-Z]\w*(?:::[A-Z]\w*)*(?:\.[a-z_]\w*)*)
              (?:\.(?<method>[a-z_]\w*[!?]?|\*)|(?<method>\[\]=?))
              (?<bare>\(\))?\z
            /x
            ANY_METHOD = "*"
            LOWER_CASE_NAME = /\A[a-z_]/

            def_node_matcher :bare_call, "(send $_ $_)"

            private

            def method_matches?(node)
              return super unless @match[:method] == ANY_METHOD

              LOWER_CASE_NAME.match?(node.method_name)
            end

            def receiver_matches?(node) = rendered(node) == @match[:receiver]

            def rendered(receiver)
              case receiver&.type
              when :const then receiver.const_name
              when :send then rendered_call(*bare_call(receiver))
              end
            end

            def rendered_call(receiver = nil, method = nil)
              prefix = method && rendered(receiver) and "#{prefix}.#{method}"
            end
          end

          # `ENV`, `Net::HTTP`: the constant, alone or as the namespace of a
          # longer one, wherever it is read rather than defined.
          class ConstantReference < Telltale
            ENTRY = /\A[A-Z]\w*(?:::[A-Z]\w*)*\z/

            def match?(node)
              node.const_type? && node.const_name == @label &&
                !defined_name?(node)
            end

            private

            def defined_name?(node)
              name = node.each_ancestor.take_while(&:const_type?).last || node
              definition = name.parent
              case definition&.type
              when :class, :module then definition.identifier.equal?(name)
              when :casgn then definition.namespace.equal?(name)
              end
            end
          end

          # `$stdin`: the global variable.
          class GlobalVariable < Telltale
            ENTRY = /\A\$\w+\z/

            def_node_matcher :global_named?, "(gvar %1)"

            def match?(node) = global_named?(node, @label.to_sym)
          end

          # Two backticks: any shell command run with backticks or `%x`.
          class Backtick < Telltale
            ENTRY = /\A``\z/

            def match?(node) = node.xstr_type?
          end

          # `RANDOM`: the SQL function called with no arguments inside any
          # string.
          class SqlFunction < Telltale
            ENTRY = /\A[A-Z_]+\z/

            def_node_matcher :match?, "(str #calls_function?)"

            private

            def calls_function?(text) = call_in_sql.match?(text)
            def call_in_sql = @call_in_sql ||= /\b#{@label}\s*\(\s*\)/i
          end

          FORMS = [
            Backtick, GlobalVariable, AnyReceiver, Receiverless,
            ConstantReference, Call
          ].freeze
          FORMS_BY_CATEGORY = {"Sql" => [SqlFunction].freeze}.freeze
        end
      end
    end
  end
end
