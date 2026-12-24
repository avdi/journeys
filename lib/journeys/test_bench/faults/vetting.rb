# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      class Faults
        # What `fail_at` refuses, read off the scout's own journey class and
        # the faults already armed. Each refusal owns its message, and the
        # first that applies is the one reported: the address's own
        # refusals, then `after_effect:`'s when the script asks for it.
        #
        # A refusal prints the call through `Address#reported_call`, so a
        # String instance is described by its class and length.
        #
        # :reek:TooManyMethods — one method per refusal.
        # :reek:FeatureEnvy — a refusal reads the address it refuses.
        class Vetting
          def initialize(journey_class:, armed:)
            @journey_class = journey_class
            @armed = armed
          end

          def refuse_address!(address)
            refuse_instanced_name_only_enactment!(address)
            refuse_instanced_rearm!(address)
            refuse_stage!(address)
          end

          # A name the scout's class does not declare may be an enactment of
          # a child it excurses, whose handovers land through the same
          # enactor; armed at `:after_effect` alone, no ask can meet it.
          def refuse_after_effect!(address) = refuse_after_effect_on_need!(address)

          # :reek:BooleanParameter — `after_effect:` is the verb's vocabulary.
          def refuse_stage_exit!(address, after:, after_effect:)
            refuse_exit_other_than_body!(address, after)
            refuse_after_effect_at_exit!(address, after_effect)
            refuse_instanced_exit!(address)
            refuse_exit_of_non_stage!(address)
            refuse_instanced_rearm!(address)
          end

          def vetted_error(address, error)
            refuse_unraisable!(error)
            build_once(address, error) if error.is_a?(Class)
            error
          end

          private

          # An effect's instance is its `unique_by:` discriminator, so a
          # handover of an enactment declared without one is always bare.
          def refuse_instanced_name_only_enactment!(address)
            name = address.name
            return unless address.instance && name_only_enactment?(name)

            bare = Address.new(name:)
            raise ArgumentError, "#{address.reported_call(:fail_at)}: #{bare.reported} declares no " \
                                 "unique_by:, so no handover of it carries an instance; " \
                                 "script #{bare.reported_call(:fail_at)}"
          end

          def refuse_instanced_rearm!(address)
            return unless @armed.key?(Address.parts(address))

            raise ArgumentError, "#{address.reported_call(:fail_at)} is already armed on this scout; " \
                                 "only one armed fault per address is supported"
          end

          def refuse_stage!(address)
            return unless stage_only_names.include?(address.name)

            raise ArgumentError, "#{address.reported_call(:fail_at)} names a stage; " \
                                 "add #{STAGE_EXIT_OPTION} to fault its exit, " \
                                 "or script the need or enactment the stage crosses"
          end

          def refuse_exit_other_than_body!(address, after)
            return if after == STAGE_EXIT

            written = address.reported_call(:fail_at, "after: #{after.inspect}")
            raise ArgumentError, "#{written}: after: takes :body, the stage's exit once its body returned"
          end

          # :reek:ControlParameter — `after_effect:` beside `after:` is what
          # is refused.
          def refuse_after_effect_at_exit!(address, after_effect)
            return unless after_effect

            raise ArgumentError, "#{reported_exit(address)} faults a stage's exit, " \
                                 "and after_effect: is for enactments; drop after_effect:"
          end

          def refuse_instanced_exit!(address)
            return unless address.instance

            bare = Address.new(name: address.name)
            raise ArgumentError, "#{reported_exit(address)}: a stage's exit has no instance; " \
                                 "script #{reported_exit(bare)}"
          end

          def refuse_exit_of_non_stage!(address)
            name = address.name
            stages = declared_stage_names
            return if stages.include?(name)

            raise ArgumentError, "#{reported_exit(address)}: #{name.inspect} is not a stage of " \
                                 "#{Journey.class_label(@journey_class)}, which declares #{stages.inspect}"
          end

          def reported_exit(address) = address.reported_call(:fail_at, STAGE_EXIT_OPTION)

          def refuse_after_effect_on_need!(address)
            return unless @journey_class.journey_needs.key?(address.name)

            raise ArgumentError, "#{address.reported_call(:fail_at)} names a need, and " \
                                 "after_effect: is for enactments; drop after_effect: to fault the ask"
          end

          def name_only_enactment?(name)
            declaration = @journey_class.journey_enactments[name] or return false
            !declaration.unique_by
          end

          def stage_only_names = declared_stage_names - @journey_class.journey_enactments.keys

          def declared_stage_names = @journey_class.journey_declarations.declared_stage_names

          def build_once(address, error_class) = Faults.build_once(error_class, Fault.description_of(address))

          # A stage rescues only `StandardError`; anything else escapes the
          # journey rather than meeting its classification.
          def refuse_unraisable!(error)
            return if standard_error_class?(error) || error.is_a?(StandardError)

            raise ArgumentError, "fail_at with: takes a StandardError class or instance, " \
                                 "since a stage rescues only StandardError"
          end

          def standard_error_class?(error) = error.is_a?(Class) && error <= StandardError
        end
      end
    end
  end
end
