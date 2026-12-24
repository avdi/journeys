# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # Two registries answering as one, nearest wins: the bench's own
      # `Provisions` first, the given registry (a file or group's own layer,
      # and everything it shadows) second. In the harness, `@fallback` is the
      # example's own `Provisions` — it holds only what *this example* wrote
      # through `provide`, which is nearer than any group, file, or
      # spec-support layer, so it answers first despite the name. For a bench
      # constructed outside RSpec (`TestBench.new(registry:)`), `Provisions`
      # is empty, so the order is unobservable there. `Provisions` already
      # speaks the registry protocol (`answers?`/`resolve`) directly, so it
      # needs no adapter here.
      #
      # Scope comes before address: the example's name-level provision
      # answers an instance a group registered by address.
      class CompositeRegistry
        def initialize(primary, fallback)
          @primary = primary
          @fallback = fallback
        end

        def answers?(name) = @primary.answers?(name) || @fallback.answers?(name)

        def resolve(name, scout)
          return @fallback.resolve(name, scout) if @fallback.answers?(name)

          @primary.resolve(name, scout)
        end
      end
    end
  end
end
