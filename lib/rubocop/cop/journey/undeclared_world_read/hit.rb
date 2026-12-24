# frozen_string_literal: true

module RuboCop
  module Cop
    module Journey
      class UndeclaredWorldRead < Base
        # One undeclared read found in a journey, with the message that
        # resolves it.
        class Hit < Data.define(:kind, :node)
          MESSAGES = {
            companion:
              "Companions: `%<read>s` reads the world through a companion from a plain method " \
              "body. A companion is a collaborator, not a free pass to read the world: make the " \
              "read a `need` asked by the stage that uses it, or hand the result straight to " \
              "an `enact` or `excurse`.",
            record:
              "Records: `%<read>s` reads rows from a plain method body. Make the read a `need` " \
              "asked by the stage that uses it, answered by a companion, or hand the result " \
              "straight to an `enact` or `excurse`."
          }.freeze
          CATEGORIES = {companion: "Companions", record: "Records"}.freeze

          def category = CATEGORIES.fetch(kind)

          def range
            whole = node.source_range
            selector = node.loc.selector or return whole
            whole.with(end_pos: selector.end_pos)
          end

          def message = MESSAGES.fetch(kind) % {read: range.source.squeeze(" \n").gsub(/\s*\n\s*/, " ")}
        end
      end
    end
  end
end
