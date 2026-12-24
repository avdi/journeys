# frozen_string_literal: true

module Journeys
  module Journey
    # What a `snapshot` declaration *is* (ADR-0008, ADR-0009): the member's
    # name and how it becomes data and comes back. `persist: false` members
    # exist in flight only; `capture:`/`restore:` are explicit lambdas;
    # `archetype:` (or the `class:` it is spelled as) names the codec.
    #
    # A value rather than a Hash, so an option nothing reads is refused where
    # it was written and a reader asking for a field nothing declared fails
    # loudly. Re-declaring a member builds a new value with `declare`, which
    # layers the new options over the old; the freeze is shallow.
    class SnapshotMember < Data.define(:name, :persist, :capture, :restore, :archetype, :class_spec)
      # The option keys a member declaration may carry, as written.
      OPTIONS = %i[persist capture restore archetype class].freeze

      # A bare option that is not a Hash names an archetype.
      def self.options_from(option) = option.is_a?(Hash) ? option : { archetype: option }

      # :reek:LongParameterList — one keyword per declared option.
      # :reek:BooleanParameter — `persist` is a recorded fact the constructor
      # defaults, not a flag that steers what it does.
      def initialize(name:, persist: true, capture: nil, restore: nil, archetype: nil, class_spec: nil)
        super(name: name.to_sym, persist:, capture:, restore:, archetype:, class_spec:)
      end

      # This member with `options` (the keys of `OPTIONS`) laid over it.
      def declare(options)
        unknown = options.keys - OPTIONS
        unless unknown.empty?
          raise ArgumentError,
                "snapshot #{name.inspect}: unknown option(s) #{unknown.inspect}; " \
                "known options are #{OPTIONS.inspect}"
        end

        renamed = options.transform_keys { _1 == :class ? :class_spec : _1 }
        with(**renamed)
      end

      # Whether the member rides a snapshot at all.
      def persist? = persist != false

      # The codec spec the member names: `archetype:`, else `class:`.
      def codec_spec = archetype || class_spec
    end
  end
end
