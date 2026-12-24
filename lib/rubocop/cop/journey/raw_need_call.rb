# frozen_string_literal: true

module RuboCop
  module Cop
    module Journey
      # Reports a call to the raw `name!` method of a `need def name!` the
      # class declares (ADR-0007). The bang is the default the framework
      # runs when nothing is provided; calling it directly skips the
      # provisioner, so a spec cannot supply the answer and the bench never
      # sees the ask. The mediated bangless reader is the way in.
      #
      # @example
      #   # bad
      #   need def clock! = Time.current
      #   stage def stamp = @at = clock!
      #
      #   # good
      #   stage def stamp = @at = clock
      class RawNeedCall < Base
        MSG = "`%<name>s` is the default of `need def %<name>s`; calling it skips the provisioner. " \
              "Ask `%<need>s`."

        def_node_matcher :need_def_name, "(send nil? :need (def $_ ...) ...)"
        def_node_matcher :own_call, "(send {nil? self} $_ ...)"

        def on_send(node)
          name = own_call(node) or return
          return unless name.end_with?("!") && declared_need_def?(node, name)

          add_offense(node, message: MSG % { name:, need: name.to_s.chomp("!") })
        end
        alias on_csend on_send

        private

        # :reek:FeatureEnvy — the class body is what is searched.
        def declared_need_def?(node, name)
          klass = node.each_ancestor(:class).first
          klass&.each_descendant(:send)&.any? { need_def_name(_1) == name }
        end
      end
    end
  end
end
