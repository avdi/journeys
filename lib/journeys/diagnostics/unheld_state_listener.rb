# frozen_string_literal: true

module Journeys
  module Journey
    module Diagnostics
      # A run that is stored crosses to its next process as its fields and its
      # snapshot members, and nothing else. An instance variable a stage
      # assigns outside them is there for the rest of this drive and gone
      # after a reload, so a later stage reads nil on a job queue and the
      # value in a one-process spec.
      #
      # It is judged at each stage boundary, for a run that is stored or is
      # made to be held in one: a durable journey, or any journey that
      # declares a snapshot member. A variable is accounted for when it is a
      # field, a member (a `persist: false` member is a memo the journey has
      # said it can rebuild), or the cache of a need the run has asked. A run
      # is told once about each variable.
      class UnheldStateListener
        BOUNDARIES = %i[stage_committed stage_waiting].freeze

        # The run's own registers, and the id its store gave it.
        FRAMEWORK = /\A@(journey_|id\z)/

        def initialize(mode: :warn)
          @mode = mode
          @asked = ObjectSpace::WeakMap.new
          @told = ObjectSpace::WeakMap.new
        end

        # :reek:ControlParameter and :reek:LongParameterList — a listener is called with the event name
        # for three, which is the protocol rather than a branch on a flag.
        def call(event, journey, **payload)
          if event == :need_resolved then asked(journey) << :"@#{payload[:need]}"
          elsif BOUNDARIES.include?(event) && held_across_reloads?(journey) then judge(journey, payload[:stage])
          end
        end

        private

        def asked(journey) = @asked[journey] ||= Set.new

        def told(journey) = @told[journey] ||= Set.new

        def held_across_reloads?(journey)
          journey.is_a?(Durable) || journey.class.journey_snapshot_members.any?
        end

        def judge(journey, stage)
          (unheld(journey) - told(journey).to_a).each do |ivar|
            told(journey) << ivar
            Diagnostics.complain(Finding.of(journey, diagnostic: :unheld_state, message: message(journey, stage, ivar)),
                                 mode: @mode)
          end
        end

        # :reek:NilCheck — a variable holding nil has nothing to lose.
        def unheld(journey)
          candidates = journey.instance_variables.grep_v(FRAMEWORK)
          (candidates - accounted_for(journey)).reject { journey.instance_variable_get(_1).nil? }
        end

        def accounted_for(journey)
          klass = journey.class
          declared = klass.journey_snapshot_members.keys + fields(klass)
          declared.map { :"@#{_1}" } + klass.journey_declarations.needs.values.map(&:ivar_name) + asked(journey).to_a
        end

        # :reek:ManualDispatch — only a durable journey declares fields.
        def fields(klass) = klass.respond_to?(:journey_fields) ? klass.journey_fields.keys : []

        def message(journey, stage, ivar)
          name = ivar.to_s.delete_prefix("@")
          "#{Journey.class_label(journey.class)} left #{stage.inspect} holding #{ivar}, which " \
            "is no field and no snapshot member, so a reload of this run loses it. Declare `snapshot :#{name}`, " \
            "or `snapshot #{name}: { persist: false }` for a value a stage can build again"
        end
      end
    end
  end
end
