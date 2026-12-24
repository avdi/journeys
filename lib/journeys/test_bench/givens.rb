# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # A lazy defaults provider supplies the base constructor keywords. The
      # travelog body and retrace call override them shallowly, nearest last.
      # A nested value is replaced whole, never merged into.
      #
      # A refusal names keys and classes, never a value: given values are
      # fixture input, often private-looking text.
      class Givens
        # The call each layer is spelled with, for refusals.
        LAYERS = { travelog: "given", example: "retrace(given:)" }.freeze

        def self.vet(pairs, journey_class:, call:)
          refuse_non_hash!(pairs, call)
          refuse_non_symbol_keys!(pairs, call)
          pairs.each_key {|key| refuse_declared!(key, journey_class, call) }
        end

        private_class_method def self.refuse_non_hash!(pairs, call)
          return if pairs.is_a?(Hash)

          class_name = pairs.class.name
          article = class_name.match?(/\A[AEIOU]/) ? "an" : "a"
          raise ArgumentError,
                "#{call} answers the constructor's keywords: a Hash (got #{article} #{class_name})"
        end

        private_class_method def self.refuse_non_symbol_keys!(pairs, call)
          odd = pairs.keys.find {|key| !key.is_a?(Symbol) } or return

          raise ArgumentError,
                "#{call}: keys are constructor keywords, Symbols (got a key of class #{odd.class})"
        end

        # `vet`, and refuses a Hash that names no keyword: a given with nothing
        # in it is one to drop.
        def self.vet_nonempty(pairs, journey_class:, call:)
          vet(pairs, journey_class:, call:)
          raise ArgumentError, "#{call} names no keyword; drop it" if pairs.empty?
        end

        # A collaborator travels as a companion and a fact is provided, so
        # a key naming either is a constructor argument the journey must not take.
        private_class_method def self.refuse_declared!(key, journey_class, call)
          declared = declared_kind(key, journey_class) or return

          kind, fix = declared
          owner = Journey.class_label(journey_class)
          raise ArgumentError, "#{call}: #{key.inspect} is a #{kind} of #{owner}; " \
                               "#{fix} it. given carries identity and input only"
        end

        # :reek:ManualDispatch — a class that is no journey declares nothing.
        private_class_method def self.declared_kind(key, journey_class)
          return unless journey_class.respond_to?(:journey_companions)
          return %w[companion accompany] if journey_class.journey_companions.key?(key)

          %w[need provide] if journey_class.journey_needs.key?(key)
        end

        def initialize(journey_class:, defaults:)
          @journey_class = journey_class
          @defaults = defaults
          @layers = LAYERS.keys.index_with { {} }
        end

        # Vets `pairs` and merges them over what the `source` layer already held.
        def take(pairs, source:)
          call = LAYERS.fetch(source) { raise ArgumentError, "no given layer #{source.inspect}" }
          self.class.vet_nonempty(pairs, journey_class: @journey_class, call:)

          @layers[source] = @layers[source].merge(pairs)
          self
        end

        def with(pairs, source:)
          previous = @layers.fetch(source) { raise ArgumentError, "no given layer #{source.inspect}" }
          take(pairs, source:)
          yield
        ensure
          @layers[source] = previous if previous
        end

        # The keys a travelog body or the retrace call gave.
        def overridden_keys = @layers.values.reduce(:merge).keys

        def overridden? = overridden_keys.any?

        def keywords = @layers.values.reduce(default_keywords, :merge)

        def build = @journey_class.new(**keywords)

        private

        def default_keywords = @default_keywords ||= @defaults.call
      end
    end
  end
end
