# frozen_string_literal: true

module Journeys
  module Journey
    module Diagnostics
      # A durable run that parks behind a waiting child is saved and later found
      # again by another process. Only its snapshot members cross, so a child no
      # persisted member holds is gone: the stage builds a fresh one on the next
      # wake, which starts at its first stage and repeats whatever that stage did.
      class UnheldWaitingChildListener
        def initialize(mode: :warn) = @mode = mode

        def call(event, journey, **payload)
          return unless event == :excursion_ended && journey.is_a?(Durable)

          child = payload[:child]
          return unless child.journey_waiting? && !held?(journey, child, payload[:address])

          Diagnostics.complain(Finding.of(journey, diagnostic: :unheld_waiting_child, message: message(journey, child)),
                               mode: @mode)
        end

        private

        # The `excursion` macro fills its member after the drive returns, so a
        # child addressed by a declared excursion's member counts as held. A
        # class named like a member is addressed by that name too, and fills nothing.
        def held?(journey, child, address)
          persisted = journey.class.journey_snapshot_members.select {|_name, member| member.persist? }.keys
          slot = persisted.include?(address) && journey.class.journey_excursions.key?(address)
          slot || persisted.any? { journey.instance_variable_get(:"@#{_1}").equal?(child) }
        end

        def message(journey, child)
          parent = Journey.class_label(journey.class)
          klass = Journey.class_label(child.class)
          "#{parent} waits at #{journey.journey_cursor.inspect} behind a #{klass} that no snapshot member holds, " \
            "so a reload of this run starts a fresh #{klass} from its first stage. Declare " \
            "`snapshot child: #{klass}` and drive `excurse(@child ||= #{klass}.new(...))`"
        end
      end
    end
  end
end
