# frozen_string_literal: true

module Journeys
  module Journey
    module Diagnostics
      # Every effect a journey hands over should be on its class's declaration,
      # so the manifest is a complete list of the edges the journey has rather
      # than a list of the ones somebody remembered to write down.
      #
      # A class that declares **no** enactment has opted out — plenty of journeys
      # never make the claim — so this stays quiet there and speaks only for a
      # class that declares some and then hands over something else. A chartered
      # class is stricter still and raises `UndeclaredEnactment` on its own; this
      # is the same check for the class that has not chartered yet.
      class UndeclaredEdgeListener
        def initialize(mode: :warn) = @mode = mode

        # :reek:ControlParameter — a listener is handed every event and answers
        # for one, which is the protocol rather than a branch on a flag.
        def call(event, journey, **payload)
          return unless event == :effect_enacted

          declarations = journey.journey_declarations
          return if declarations.enactments.empty?

          key = payload[:effect]
          return if declarations.declares_enactment?(key)

          Diagnostics.complain(Finding.of(journey, diagnostic: :undeclared_edges, effect: key,
                                                   message: off_manifest(journey, key)), mode: @mode)
        end

        private

        # :reek:UtilityFunction — the sentence is the listener's whole opinion.
        def off_manifest(journey, key)
          "#{Journey.class_label(journey.class)} handed over " \
            "#{key.inspect}, which its class never declares — a manifest is " \
            "worth having only when it is complete; declare it with " \
            "`enact def #{key}!` or `transact def #{key}!`"
        end
      end
    end
  end
end
