# frozen_string_literal: true

require "time"

module Journeys
  # Characterizes a kind of value for a slot: === (membership) plus an optional
  # #to_data/#from_data codec and an optional #example. Subclass to override;
  # base defaults delegate to a held class.
  class Archetype
    def initialize(klass = nil) = @klass = klass

    def ===(obj)        = @klass === obj
    def example(...)    = @klass.new(...)
    def to_data(obj)    = obj
    def from_data(data) = data && @klass.new(**data.transform_keys(&:to_sym))

    # Identity codec; the always-matching fallback for primitives/plain data.
    class Verbatim < Archetype
      def to_data(obj)    = obj
      def from_data(data) = data
    end

    # serializable_hash out; known-class splat in. Preserves the old
    # `class:`-kwarg behavior for plain serializable objects.
    class Serializable < Archetype
      def to_data(obj) = obj&.serializable_hash
    end

    # Nested journeys (and journey-shaped value objects) via the ADR-0008 protocol.
    # A Time crosses a JSON column as text, so it is written as ISO 8601 to the
    # nanosecond and parsed on the way back; anything else would hand a restored
    # run a String where it had a Time.
    class Timestamp < Archetype
      def to_data(obj)    = obj&.iso8601(9)
      def from_data(data) = data.is_a?(String) ? ::Time.iso8601(data) : data
    end

    class JourneySnapshot < Archetype
      def to_data(obj)    = obj&.to_journey_snapshot
      def from_data(data) = data && @klass.from_journey_snapshot(data)
    end

    # An array of an element archetype. Built from the `[Klass]` notation.
    class Array < Archetype
      def initialize(element)
        super()
        @element = element
      end

      # :reek:FeatureEnvy — membership checking is inherently about `obj`.
      def ===(obj)        = obj.is_a?(::Array) && obj.all? { @element === _1 }
      def to_data(obj)    = obj && Array(obj).map { @element.to_data(_1) }
      def from_data(data) = data && Array(data).map { @element.from_data(_1) }

      def example(...)
        raise NotImplementedError,
              "Array archetype has no single #example; call #example on the element archetype"
      end
    end

    class << self
      def registry = @registry ||= []
      def register(try) = registry.push(try)

      # First non-nil of the resolution chain wins. Recognizer and maker are
      # one fused `try` callable: it returns the made archetype or nil.
      def for(klass) = resolution_chain.lazy.filter_map { _1.call(klass) }.first

      private

      # :reek:ManualDispatch — protocol probing is the point.
      def resolution_chain
        [
          ->(klass) { Array.new(Archetype.for(klass.first)) if klass.is_a?(::Array) },
          ->(klass) { klass.to_archetype if klass.respond_to?(:to_archetype) },
          ->(klass) { klass if archetype_shaped?(klass) },
          *registry.reverse,
          ->(klass) { Timestamp.new(klass) if klass == ::Time },
          ->(klass) { JourneySnapshot.new(klass) if journey_snapshot_protocol?(klass) },
          ->(klass) { Serializable.new(klass) if serializable?(klass) },
          ->(klass) { Verbatim.new(klass) }
        ]
      end

      # :reek:ManualDispatch — protocol probing is the point.
      def journey_snapshot_protocol?(klass)
        klass.respond_to?(:from_journey_snapshot) &&
          klass.is_a?(Class) && klass.method_defined?(:to_journey_snapshot)
      end

      # :reek:ManualDispatch — protocol probing is the point.
      def serializable?(klass)
        klass.is_a?(Class) && klass.method_defined?(:serializable_hash)
      end

      # An Archetype instance, or any duck-typed object carrying === and the codec.
      # :reek:ManualDispatch — duck-typed shape check.
      def archetype_shaped?(klass)
        klass.is_a?(Archetype) ||
          (klass.respond_to?(:===) && klass.respond_to?(:to_data) && klass.respond_to?(:from_data) &&
            !klass.is_a?(Module))
      end
    end
  end
end

module Kernel
  private

  # Conversion function mirroring Array()/Integer(): Archetype(klass) delegates
  # to Journeys::Archetype.for(klass). The Archetype constant and this
  # method coexist like the Array class and Array() — parens/args disambiguate.
  # :reek:UncommunicativeMethodName — deliberately mirrors Array()/Integer().
  def Archetype(klass) = Journeys::Archetype.for(klass)
end
