# frozen_string_literal: true

module RuboCop
  module Cop
    module Journey
      module Held
        # A configuration entry a cop cannot read. Its message names the cop
        # and the entry to fix.
        class Unreadable < ArgumentError; end

        # A cop's `Held` configuration, read once: per category, the exact
        # number of hits each file may still hold. A category written with no
        # files holds none.
        class Allowances
          ERRORS = {
            not_a_map:
              "%<cop_name>s: Held must map each category to its files.",
            not_a_file_map:
              "%<cop_name>s: Held %<category>s must map each file to a count.",
            unknown_category:
              "%<cop_name>s: unknown category `%<category>s` in Held.",
            not_a_count:
              "%<cop_name>s: Held %<category>s count for %<path>s must be a " \
              "positive integer."
          }.freeze

          attr_reader :categories

          def initialize(held, cop_name:, categories:)
            @cop_name = cop_name
            @categories = categories
            @counts = read_map(held, :not_a_map).to_h {|category, files|
              [category, read_map(files, :not_a_file_map, category:)]
            }
            refuse_unknown_category
            @counts.each {|category, counts| counts.each {|path, count| check_count(category, path, count) } }
          end

          def held(category, path) = @counts.fetch(category, {}).fetch(path, 0)

          private

          def read_map(entry, refusal, **facts)
            case entry
            in Hash then entry
            in nil then {}
            else refuse(refusal, **facts)
            end
          end

          def refuse_unknown_category
            unknown = (@counts.keys - categories).first and
              refuse(:unknown_category, category: unknown)
          end

          def check_count(category, path, count)
            refuse(:not_a_count, category:, path:) unless positive_count?(count)
          end

          def positive_count?(count) = count.is_a?(Integer) && count.positive?

          def refuse(kind, **facts) = raise Unreadable, ERRORS[kind] % {cop_name: @cop_name, **facts}
        end
      end
    end
  end
end
