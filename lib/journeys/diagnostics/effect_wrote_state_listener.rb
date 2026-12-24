# frozen_string_literal: true

module Journeys
  module Journey
    module Diagnostics
      # An action writes no journey state (ADR-0041): it hands something to the
      # world, and a result the journey reads comes back as a need or a
      # transact. The `Journey/EnactmentAction` cop reads an action's body; this
      # sees what the action wrote however it got there, a helper the body
      # called included, by watching each action a handover runs
      # (`ActionWatch`) and reading the names it touched off `:effect_enacted`.
      #
      # It speaks only for an action that really ran: an intercepted one
      # touched nothing. A transact's action is watched the same way, since
      # its body follows the action rules.
      #
      # A host holds the sites it knows about by subclassing and answering
      # `held_writes`: per class label and effect, the names that effect may
      # still write. A held effect that writes anything else is reported.
      #
      # A watch that could not picture the journey says so, naming the class
      # of what stopped it, and that is reported too: a check that cannot
      # look is not one that found nothing.
      class EffectWroteStateListener
        STEERING = "a result the journey reads is a need, " \
                   "or a transact if repeating the effect would be harmful"

        HOLDS_NOTHING = {}.freeze

        def initialize(mode: :warn) = @mode = mode

        def watches_actions? = true

        # :reek:ControlParameter — a listener is handed every event and answers
        # for one, which is the protocol rather than a branch on a flag.
        def call(event, journey, **payload)
          return unless event == :effect_enacted

          sentence = sentence_for(Journey.class_label(journey.class), **payload)
          return unless sentence

          Diagnostics.complain(Finding.of(journey, diagnostic: :effect_wrote_state, effect: payload[:effect],
                                                   message: sentence), mode: @mode)
        end

        # Class label => effect => the names it may still write.
        def held_writes = HOLDS_NOTHING

        private

        def sentence_for(label, effect:, touched: [], unpictured: nil, **)
          action = "#{label}'s #{effect}"
          unheld = touched - held_writes.dig(label, effect).to_a
          if unpictured then unwatched_sentence(action, unpictured)
          elsif unheld.any? then wrote_sentence(action, unheld)
          end
        end

        # :reek:UtilityFunction — the sentence is the listener's whole opinion.
        def unwatched_sentence(action,
                               unpictured)
          "effect_wrote_state: #{action} could not be watched (#{unpictured})"
        end

        # :reek:UtilityFunction — the sentence is the listener's whole opinion.
        def wrote_sentence(action,
                           names)
          "effect_wrote_state: #{action} wrote #{names.join(', ')} — #{STEERING}"
        end
      end
    end
  end
end
