# frozen_string_literal: true

module RuboCop
  module Cop
    module Journey
      class ImplicitWorld < Base
        # One telltale found in a journey, with the message that resolves it.
        class Hit < Data.define(:telltale, :node)
          MESSAGES = {
            "Randomness" => {
              plain:
                "Randomness: `%<telltale>s` draws from the process's random " \
                "source inside a journey. Name the draw as a need asked " \
                "by the stage that uses it, with the plain call as its " \
                "default: `need(:picked_candidate) { " \
                "candidates.sample }`."
            },
            "Time" => {
              plain:
                "Time: `%<telltale>s` reads the process clock inside a " \
                "journey. Name the instant as a need with `as: Time`, asked " \
                "by the stage that uses it (an enactment receives it " \
                "through its `docket payload:`).",
              wait:
                "Time: `%<telltale>s` waits on the process clock inside a " \
                "journey. Wait with `wait for: seconds` instead.",
              deadline:
                "Time: `%<telltale>s` bounds a call by the process clock " \
                "inside a journey. Bound it with a deadline wake " \
                "(`wait on: … | Wake.at(deadline)`) or the companion's own " \
                "timeout.",
              row_stamp:
                "Time: `%<telltale>s` reads a row's timestamp inside a " \
                "journey. If this is the run's own row, name the instant as " \
                "a need whose default reads it, asked by the stage that " \
                "uses it."
            },
            "Environment" => {
              plain:
                "Environment: `%<telltale>s` reads the process environment " \
                "inside a journey. Read it from the application's " \
                "configuration through a companion, or take it as a " \
                "constructor input the caller supplies."
            },
            "Files" => {
              plain:
                "Files: `%<telltale>s` touches the file system inside a " \
                "journey. Inject a companion that reads or writes it, and " \
                "ask it inside a named need."
            },
            "Network" => {
              plain:
                "Network: `%<telltale>s` reaches the network inside a " \
                "journey. Inject a companion that makes the request, and ask " \
                "it inside a named need."
            },
            "Globals" => {
              plain:
                "Globals: `%<telltale>s` reaches a global past the journey's " \
                "seams. Reach it in a need or companion default, or else " \
                "take it as a constructor input."
            },
            "Sql" => {
              plain:
                "Sql: `%<telltale>s()` draws from the database's random " \
                "source inside a journey. Move the query into a companion, " \
                "or order deterministically."
            }
          }.freeze

          def category = telltale.category
          def range = telltale.range(node)

          def message
            templates = MESSAGES.fetch(category)
            template = templates.fetch(telltale.variant) { templates.fetch(:plain) }
            template % {telltale: telltale.label}
          end
        end
      end
    end
  end
end
