# frozen_string_literal: true

module Journeys
  module Journey
    # Which haven persists each durable journey class (ADR-0034): a registry for
    # the whole deployment rather than an outfit slot, because a run has to be
    # restored from the same place by every process and every drive — the web
    # request that launched it, the job that finds it, the retry that finds it
    # again — whatever outfit each happens to wear.
    #
    # Keyed by class name, so a code reload that replaces the class keeps its
    # entry. Registering a class is the claim that its storage exists, so the
    # registry answers nothing for a class nobody registered: `for` raises
    # `NoHaven` rather than falling back to anything.
    class HavenRegistry
      def initialize(entries = {}) = @entries = entries.transform_keys(&:to_s)

      # A registry holding every entry of this one, and `entries` over them.
      def with(entries) = self.class.new(@entries.merge(entries.transform_keys(&:to_s)))

      def register(class_name, haven)
        @entries[class_name.to_s] = haven
        self
      end

      # The haven for a durable class, found by its declaring journey's name so
      # every subclass of that journey lands where the journey does.
      def for(klass)
        @entries.fetch(klass.journey_declarer.name) { raise NoHaven, klass }
      end

      def registered?(klass) = @entries.key?(klass.journey_declarer.name)

      def havens = @entries.values.uniq
    end

    # The process's registry: what the framework seeds at require time and a host's
    # initializers add to or override.
    @default_havens = HavenRegistry.new
    def self.default_havens = @default_havens

    def self.havens = Fiber[:journey_havens] || default_havens

    # A scoped registry for an example or a script: every run built, found or
    # written inside the block uses it, and the process registry is untouched.
    def self.with_havens(registry)
      previous = Fiber[:journey_havens]
      Fiber[:journey_havens] = registry
      yield
    ensure
      Fiber[:journey_havens] = previous
    end
  end
end
