# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      class StoreFaults
        # What `refuse_write`, `refuse_ending` and `refuse_lodging` refuse at
        # the call, read off the example's havens and the scripts already
        # armed. Each refusal owns its message, and the first that applies is
        # the one reported.
        #
        # :reek:TooManyMethods — one method per refusal.
        # :reek:FeatureEnvy — a refusal reads the call it refuses.
        class Vetting
          def initialize(faults:, armed:)
            @faults = faults
            @armed = armed
          end

          def refuse_call!(call)
            refuse_unreached!(call)
            refuse_undurable!(call)
            refuse_unregistered!(call)
            refuse_unwritten_run!(call)
            refuse_lodging_of_a_run!(call)
            refuse_finished_at!(call)
            refuse_finished_into!(call)
            refuse_undeclared_stage!(call)
            refuse_unraisable!(call)
            refuse_unbuildable!(call)
            refuse_once_and_times!(call)
            refuse_uncounted_times!(call)
            refuse_rearm!(call)
          end

          private

          def refuse_unreached!(call)
            return if @faults.reaches?(Journey.havens)

            raise ArgumentError, "#{call.description} cannot reach a run's writes: this example's haven " \
                                 "registry was replaced wholesale " \
                                 "(Journey.with_havens(HavenRegistry.new(…))); build the replacement " \
                                 "from Journey.havens.with(…), as with_memory_havens does"
          end

          def refuse_undurable!(call)
            return if call.durable?

            raise ArgumentError,
                  "#{call.verb} takes a durable journey class or run; #{call.label} is not durable"
          end

          def refuse_unregistered!(call)
            klass = call.klass
            return if Journey.havens.registered?(klass)

            raise ArgumentError, "#{Journey.class_label(klass)} has no haven in this example; " \
                                 "register it before scripting its refusals"
          end

          def refuse_unwritten_run!(call)
            return unless call.run? && call.kind != :lodging && !call.subject.id

            label = call.label
            raise ArgumentError, "#{label} has not been written, so it has no id to address; " \
                                 "its first write is its lodging: refuse_lodging(#{label})"
          end

          def refuse_lodging_of_a_run!(call)
            return unless call.run? && call.kind == :lodging

            raise ArgumentError,
                  "refuse_lodging takes a class: a run's first write has no id to address it by"
          end

          def refuse_finished_at!(call)
            return unless call.at == FINISHED

            raise ArgumentError, "`:finished` is where a run ends, not a stage a write is refused at; " \
                                 "refuse_ending(#{call.label}) refuses the write that ends it"
          end

          def refuse_finished_into!(call)
            return unless call.into == FINISHED

            raise ArgumentError,
                  "the write that arrives is the run's ending: refuse_ending(#{call.label}, at: :arrive)"
          end

          def refuse_undeclared_stage!(call)
            declared = call.klass.journey_declarations.declared_stage_names
            unknown = ([call.at, call.into].compact - declared).first or return

            raise ArgumentError,
                  "unknown stage #{unknown.inspect} for #{call.label}; it declares #{declared.inspect}"
          end

          # A `StoreError` is in the `StageError` family, outside
          # `StandardError`, so it is asked about first.
          def refuse_unraisable!(call)
            return if call.store_error? || standard_error?(call.error)

            raise ArgumentError, "#{call.verb} with: takes the StandardError the store answers with, " \
                                 "class or instance, or a Journey::StoreError to raise as given"
          end

          def refuse_unbuildable!(call)
            error = call.error
            Faults.build_once(error, "#{call.description} scripted refusal") if error.is_a?(Class)
          end

          def refuse_once_and_times!(call)
            raise ArgumentError, "say once: or times:, not both" if call.once && call.times
          end

          def refuse_uncounted_times!(call)
            times = call.times or return
            return if times.is_a?(Integer) && times.positive?

            raise ArgumentError, "times: counts writes from 1"
          end

          def refuse_rearm!(call)
            address = call.address
            return unless @armed.any? { !_1.spent? && _1.address == address }

            raise ArgumentError, "#{call.description} is already armed in this example; " \
                                 "only one script per address is supported"
          end

          def standard_error?(error)
            error.is_a?(Class) ? error <= StandardError : error.is_a?(StandardError)
          end
        end
      end
    end
  end
end
