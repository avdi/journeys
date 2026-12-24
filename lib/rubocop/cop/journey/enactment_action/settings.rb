# frozen_string_literal: true

require_relative "rules"

module RuboCop
  module Cop
    module Journey
      class EnactmentAction < Base
        # The cop's configuration, read once: how many statements an action
        # may hold, and the held allowances. A configuration the cop cannot
        # read raises, naming the entry to fix.
        class Settings
          NOT_A_MAXIMUM = "Journey/EnactmentAction: MaxStatements must be a positive integer."

          attr_reader :max_statements, :allowances

          def initialize(cop_config)
            @max_statements = cop_config.fetch("MaxStatements", 1)
            refuse_maximum unless @max_statements.is_a?(Integer) && @max_statements.positive?
            @allowances = Held::Allowances.new(cop_config["Held"], cop_name: "Journey/EnactmentAction",
                                                                   categories: Rules::CATEGORIES)
          end

          private

          def refuse_maximum = raise Held::Unreadable, NOT_A_MAXIMUM
        end
      end
    end
  end
end
