# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # A recording null: the ladder's last rung answers a stand-in for
      # any need nothing else said anything about. It accepts any message,
      # journals it, and hands back another stand-in on the same path — so a
      # chain like `completion.succeeded?` journals `succeeded?` and a chain
      # like `completion.usage.total_tokens` journals `usage` then
      # `total_tokens`, each on its own stand-in.
      #
      # Every ask gets its own stand-in, journaled under the asked address,
      # so two instances of one need are two stand-ins.
      #
      # A stand-in that resolved but was never messaged is not a finding —
      # nothing was hand-waved until somebody asked it something — which is
      # why journaling happens here, on the first message, rather than at
      # resolution.
      #
      # `BasicObject` because a stand-in answers *any* message, including ones
      # `Object` itself defines; `==`/`equal?` are left as `BasicObject`'s own
      # (identity), deliberately unrecorded — a comparison is not a hand-wave
      # the way reading a value off the answer is.
      class StandIn < BasicObject
        def initialize(need, journal:, path: [])
          @need = need
          @journal = journal
          @path = path
        end

        def method_missing(name, *, **, &)
          @journal.stand_in_asked(@need, name, path: @path)
          StandIn.new(@need, journal: @journal, path: @path + [name])
        end

        def respond_to_missing?(*) = true

        def inspect = "#<StandIn #{@need.printed}#{@path.map { ".#{_1}" }.join}>"

        def to_s = inspect

        def nil? = false

        def ! = false
      end
    end
  end
end
