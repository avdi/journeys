# frozen_string_literal: true

require_relative "tally"
require_relative "allowances"

module RuboCop
  module Cop
    module Journey
      module Held
        # Reports a file's hits against what `Held` allows, for a cop whose
        # hits are counted per category and file. Held is a ratchet: more
        # hits than held reports every hit with the counts, and fewer reports
        # the stale allowance on the first line, naming the number to set. A
        # configuration the cop cannot read is reported once per run.
        #
        # The including cop defines `REPORTED_CONFIG_ERRORS`, an
        # `ObjectSpace::WeakMap`, and hands each hit over with a `category`,
        # a `range` and a `message`.
        module Ratchet
          private

          def report_held(hits, allowances)
            tallies = tallies_of(hits, allowances)
            tallies.flat_map(&:overages).each do |range, message|
              add_offense(range, message:)
            end
            stale = tallies.select(&:stale?).map(&:stale_message)
            report_stale(stale.join(" ")) unless stale.empty?
          end

          def tallies_of(hits, allowances)
            grouped = hits.group_by(&:category)
            path = config.path_relative_to_config(processed_source.file_path)
            allowances.categories.map do |category|
              Tally.new(cop_name:, category:, hits: grouped.fetch(category, []),
                        held: allowances.held(category, path))
            end
          end

          def report_stale(message)
            if processed_source.lines.empty?
              add_global_offense(message)
            else
              add_offense(processed_source.buffer.line_range(1), message:)
            end
          end

          def report_config_error(message)
            return if config_error_reported?

            self.class::REPORTED_CONFIG_ERRORS[config] = true
            add_global_offense(message.delete_prefix("#{cop_name}: "))
          end

          def config_error_reported? = self.class::REPORTED_CONFIG_ERRORS.key?(config)
        end
      end
    end
  end
end
