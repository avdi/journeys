# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # The one rule every bench store answers by (ADR-0038): an address's
      # own entry, else its name's entry, which serves every instance. A key
      # is an address or a plain name; a plain name is held unchecked, since
      # the companion registry shares this storage. Storing an address again
      # replaces its entry.
      class ProvisionTable
        # The entry that answered: the key it was stored under (a Need, from
        # a provide), and its value, which may itself be nil or false — a
        # standing provision of nil is still a provision.
        Match = Data.define(:address, :value)

        # The refusal a registry raises for a key nothing answers.
        def self.unanswered(key) = ArgumentError.new("registry has no factory for #{Address.reported(key)}")

        def initialize = @entries = {}

        def store(key, value) = @entries[slot(key)] = Match.new(address: key, value:)

        def match(key)
          name, instance = slot(key)
          @entries[[name, instance]] || @entries[[name, nil]]
        end

        def answers?(key) = !!match(key)

        private

        def slot(key) = Address.parts(key)
      end
    end
  end
end
