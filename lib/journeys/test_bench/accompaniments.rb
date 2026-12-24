# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # One scope's `accompany` answers. The bench keeps the example's own
      # here for a bare traversal, which reads them through the standing
      # outfit's `companions[name]`; like `Provisions`, that answers only what
      # the example wrote, since a group's `accompany` and the standing
      # companions answer scouts. A scout keeps one per scope it reads. A
      # factory is called once and its answer kept, so every read gets the
      # same companion.
      class Accompaniments
        def initialize
          @entries = {}
          @resolved = {}
        end

        def accompany(*names, **pairs, &block)
          Accompaniment.from(names, pairs, block).each {|accompaniment| add(accompaniment) }
        end

        def add(accompaniment) = @entries[accompaniment.key] = accompaniment

        def answers?(name) = @entries.key?(name.to_sym)

        def [](name)
          key = name.to_sym
          @resolved.fetch(key) { @resolved[key] = entry(key).answer }
        end

        private

        def entry(key) = @entries.fetch(key) { raise UnmetCompanion, unanswered_message(key) }

        def unanswered_message(key)
          name = key.inspect
          "companion #{name}: this example accompanied nothing by that name; a bare traversal " \
            "reads only the example's own accompany(#{name}) { … }, and a retrace reads the " \
            "group's and the standing ones too"
        end
      end
    end
  end
end
