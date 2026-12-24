# frozen_string_literal: true

module Journeys
  module Journey
    module Diagnostics
      # The shadowing rule: one name, one default. An inline `need(:foo) { … }`
      # in a stage body, for a key the class already declares, hides the class's
      # default behind a body nobody reading the declaration would look in — and
      # the two drift apart silently, because nothing ever runs both.
      #
      # A bodyless inline `need(:foo)` never reaches here: with no block to
      # shadow with, it resolves through the registry and reports `via:
      # :declared`. `payload[:inline]` — a block genuinely given at *this* call
      # site — is what actually decides it, not `via:`: a provisioner rung can
      # answer ahead of the inline block (a bench stand-in or archetype
      # standing in under an isolated scout, ADR-0030) without the shadow it
      # would have caused ceasing to exist.
      class ShadowedNeedListener
        def initialize(mode: :warn) = @mode = mode

        # :reek:ControlParameter — a listener is handed every event and answers
        # for one, which is the protocol rather than a branch on a flag.
        def call(event, journey, **payload)
          return unless event == :need_resolved && payload[:inline]

          key = payload[:need]
          return unless journey.journey_declarations.declares_need?(key)

          Diagnostics.complain(Finding.of(journey, diagnostic: :no_shadowed_needs, need: key,
                                                   message: shadowing(journey, key)), mode: @mode)
        end

        private

        # :reek:UtilityFunction — the sentence is the listener's whole opinion.
        def shadowing(journey, key)
          "#{Journey.class_label(journey.class)} resolved #{key.inspect} " \
            "from a block in its stage body, shadowing the declaration its " \
            "own class carries — one name, one default"
        end
      end
    end
  end
end
