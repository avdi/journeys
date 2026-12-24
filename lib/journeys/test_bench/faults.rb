# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # A scout's scripted faults: each an exception raised at a crossing
      # inside the bench's own seams (the provisioner's ask, the enactor's
      # handover, the `StageHook`'s stage exit), so the journey's own
      # `Attempt` classifies it — a snag, or terminal by the class's
      # `fail_on`. Keyed by address, and deep by address: a child driven
      # under the scout's outfit crosses the same asks and handovers, though
      # only the scout's own journey has a stage exit to fault. A bare
      # address strikes every instance of its name; an instanced one
      # strikes that instance, ahead of its name's bare fault.
      # What `script` refuses is `Vetting`'s, read off the scout's own
      # journey class only.
      #
      # The address is the base `Address`, since whether it names a need or
      # an enactment is known only when something crosses it. A need's ask
      # strikes with its `Need`, a handover with its `Effect`, whose instance
      # is the `unique_by:` discriminator; both look up the same armed slot.
      #
      # The journal holds the error's class name, never its message, since an
      # instance's message is whatever the example wrote into it. A struck
      # crossing is journaled under the address it struck, beside the address
      # of the script that struck it.
      #
      # :reek:BooleanParameter — `once:` and `after_effect:` are the verb's
      # vocabulary.
      class Faults
        # The crossing points a fault fires at: the ask or the handover, or
        # only the moment after the handover's effect landed, or a stage's
        # exit, once its body returned and before its boundary is written.
        BEFORE_THE_EFFECT = %i[need before_effect].freeze
        AFTER_THE_EFFECT = %i[after_effect].freeze
        STAGE_EXIT = :body
        AT_THE_STAGE_EXIT = [STAGE_EXIT].freeze
        STAGE_EXIT_OPTION = "after: :body"

        Fault = Data.define(:address, :error, :once, :points) do
          def self.description_of(address,
                                  option = nil)
            "#{address.reported_call(:fail_at, option)} scripted fault"
          end

          # The armed table's key: the address as `[name, instance]`, which a
          # struck key of any kind looks up.
          def slot = Address.parts(address)

          def strikes_at?(point) = points.include?(point)

          # A class is raised afresh, so each firing carries its own backtrace;
          # an instance is raised as given, so every firing after the first
          # carries the first one's.
          def raise!
            raise error, description if error.is_a?(Class)

            raise error
          end

          private

          def description
            self.class.description_of(address,
                                      (STAGE_EXIT_OPTION if points == AT_THE_STAGE_EXIT))
          end
        end

        # A class that needs more than a message to construct is refused at
        # the call that scripts it, rather than where the script fires, where
        # whatever its constructor raised would read as the scripted error.
        def self.build_once(error_class, description)
          error_class.exception(description)
        rescue StandardError => refused
          raise ArgumentError, "#{error_class.name || error_class.inspect} cannot be built from a message " \
                               "alone; pass it as an instance (its constructor raised #{refused.class})",
                cause: nil
        end

        def initialize(journal:, journey_class:)
          @journal = journal
          @armed = {}
          @vetting = Vetting.new(journey_class:, armed: @armed)
        end

        # `parts` is a name, a name and an instance, or a written address;
        # `after: :body` makes the name a stage, faulted at its exit.
        def script(*parts, with:, once: false, after_effect: false, after: nil)
          address = base_address(parts)
          points = after ? exit_points(address, after, after_effect) : crossing_points(address, after_effect)
          fault = Fault.new(address:, error: @vetting.vetted_error(address, with), once:, points:)
          @armed[fault.slot] = fault
          @journal.record(kind: :fault_scripted, key: address,
                          payload: { error: label(with), once:, after_effect:, after: }.compact)
        end

        # The provisioner strikes at `:need` with the asked `Need`, the
        # enactor at `:before_effect` and `:after_effect` with the handover's
        # `Effect`, and the `StageHook` at `:body` with the stage's name. A
        # `once:` fault disarms as it fires.
        # :reek:FeatureEnvy — the fault struck is what is journaled and raised.
        def strike(address, at:)
          fault = armed_fault_for(address, at)
          return unless fault

          @armed.delete(fault.slot) if fault.once
          @journal.record(kind: :fault, key: address, payload: { at:, scripted: fault.address })
          fault.raise!
        end

        private

        # A `Need` is rebuilt as the base kind, since equality includes it.
        def base_address(parts)
          coerced = Address.coerce(*parts)
          Address.new(name: coerced.name, instance: coerced.instance)
        end

        # :reek:ControlParameter — `after_effect:` picks the points.
        def crossing_points(address, after_effect)
          @vetting.refuse_address!(address)
          return BEFORE_THE_EFFECT unless after_effect

          @vetting.refuse_after_effect!(address)
          AFTER_THE_EFFECT
        end

        def exit_points(address, after, after_effect)
          @vetting.refuse_stage_exit!(address, after:, after_effect:)
          AT_THE_STAGE_EXIT
        end

        # The address's own instanced fault first, then its name's bare one.
        # :reek:ControlParameter — the crossing point is what decides.
        def armed_fault_for(address, at)
          name, instance = Address.parts(address)
          [[name, instance], [name, nil]].uniq.filter_map {|slot| @armed[slot] }
            .find {|fault| fault.strikes_at?(at) }
        end

        # :reek:FeatureEnvy — naming the error's class is the job.
        def label(error)
          error_class = error.is_a?(Class) ? error : error.class
          error_class.name || error_class.inspect
        end
      end
    end
  end
end
