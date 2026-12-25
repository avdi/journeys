# frozen_string_literal: true

module Journeys
  module Journey
    module Diagnostics
      # A durable run that parks behind a waiting child is saved and later found
      # again by another process. Only its snapshot members cross, so a child no
      # persisted member holds is gone: the stage builds a fresh one on the next
      # wake, which starts at its first stage and repeats whatever that stage did.
      #
      # An excursion's child is judged when the excursion ends. A detached child
      # is judged when its parent parks, since a detachment has no end of its
      # own; the detached children are remembered weakly, by identity.
      class UnheldWaitingChildListener
        def initialize(mode: :warn)
          @mode = mode
          @detached = ObjectSpace::WeakMap.new
        end

        # :reek:ControlParameter — a listener is handed every event and answers
        # for three, which is the protocol rather than a branch on a flag.
        def call(event, journey, **payload)
          return unless journey.is_a?(Durable)

          case event
          when :excursion_ended then judge_excursion(journey, payload[:child], payload[:address])
          when :child_detached then @detached[payload[:child]] = true
          when :stage_waiting then unheld_detachments(journey).each { complain(journey, detached_message(journey, _1)) }
          end
        end

        private

        def judge_excursion(journey, child, address)
          return unless child.journey_waiting? && !held?(journey, child, address)

          complain(journey, message(journey, child))
        end

        def unheld_detachments(journey)
          journey.journey_children.select {|child|
            @detached.key?(child) && !child.journey_over? && !member_holds?(journey, child)
          }
        end

        def complain(journey, message)
          Diagnostics.complain(Finding.of(journey, diagnostic: :unheld_waiting_child, message:), mode: @mode)
        end

        # The `excursion` macro fills its member after the drive returns, so a
        # child addressed by a declared excursion's member counts as held. A
        # class named like a member is addressed by that name too, and fills nothing.
        def held?(journey, child, address)
          slot = persisted_members(journey).include?(address) && journey.class.journey_excursions.key?(address)
          slot || member_holds?(journey, child)
        end

        # A member holds a child as its value, or among the children of a list.
        def member_holds?(journey, child)
          persisted_members(journey).any? {|name|
            held = journey.instance_variable_get(:"@#{name}")
            held.is_a?(Array) ? held.any? { _1.equal?(child) } : held.equal?(child)
          }
        end

        def persisted_members(journey)
          journey.class.journey_snapshot_members.select {|_name, member| member.persist? }.keys
        end

        def message(journey, child)
          parent = Journey.class_label(journey.class)
          klass = Journey.class_label(child.class)
          "#{parent} waits at #{journey.journey_cursor.inspect} behind a #{klass} that no snapshot member holds, " \
            "so a reload of this run starts a fresh #{klass} from its first stage. Declare " \
            "`snapshot child: #{klass}` and drive `excurse(@child ||= #{klass}.new(...))`"
        end

        def detached_message(journey, child)
          parent = Journey.class_label(journey.class)
          klass = Journey.class_label(child.class)
          "#{parent} waits at #{journey.journey_cursor.inspect} with a detached #{klass} that no snapshot member " \
            "holds, so a reload of this run detaches a fresh #{klass}, which starts from its first stage. Declare " \
            "`snapshot children: [#{klass}]` and detach once: `@children ||= [detach(#{klass}, ...)]`"
        end
      end
    end
  end
end
