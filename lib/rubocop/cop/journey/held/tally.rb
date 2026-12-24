# frozen_string_literal: true

module RuboCop
  module Cop
    module Journey
      module Held
        # One category's hits in a file, against what `Held` allows it.
        class Tally < Data.define(:cop_name, :category, :hits, :held)
          OVER = " %<held>d %<category>s held in this file, %<found>d found."
          STALE =
            "Held allows %<held>d %<category>s in this file, which now holds " \
            "%<found>d; set it to %<found>d under " \
            "`%<cop_name>s: Held: %<category>s:` in .rubocop.yml."
          STALE_NONE =
            "Held allows %<held>d %<category>s in this file, which now holds " \
            "none; delete its entry under " \
            "`%<cop_name>s: Held: %<category>s:` in .rubocop.yml."

          def stale? = found < held

          # Each hit's range and message, when the file holds more hits than
          # Held allows.
          def overages
            return [] unless found > held

            hits.map { [_1.range, _1.message + counts] }
          end

          def stale_message
            template = found.zero? ? STALE_NONE : STALE
            template % {held:, category:, found:, cop_name:}
          end

          private

          def found = hits.size

          def counts = held.zero? ? "" : OVER % {held:, category:, found:}
        end
      end
    end
  end
end
