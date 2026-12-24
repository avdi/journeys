# frozen_string_literal: true

require "journeys/class_label"

module Journeys
  module Journey
    class TestBench
      class StoreFaults
        # One write refused: the run it was for (nil for a lodging write,
        # which comes before any id), the kind of write (`:lodging`,
        # `:boundary` or `:ending`), the stage on disk (nil for a lodging
        # write) and the label of the error raised, never its message.
        Refused = Data.define(:run_id, :write, :stage, :error)

        # One write a run's lodging is about to make, as a script reads it:
        # its kind, the stage the lodging last wrote or restored, the stage the
        # run is headed into, and the haven that classifies a refusal of it.
        class Write < Data.define(:journey, :kind, :stage, :into, :haven)
          def refused(error)
            Refused.new(run_id: journey.id, write: kind, stage:, error: Journey.class_label(error.class))
          end
        end

        # A class subject: every run that is one.
        class Family < Data.define(:klass)
          def run? = false

          def label = Journey.class_label(klass)

          def address = klass

          def addresses?(journey) = journey.is_a?(klass)
        end

        # A run subject: its id within its family, whichever object holds it.
        class Run < Data.define(:run)
          def run? = true

          def klass = run.class

          # By its family, and by its id once it has one.
          def label
            class_label = Journey.class_label(klass)
            id = klass.include?(Durable) && run.id
            id ? "#{class_label} #{id}" : class_label
          end

          def address = [declarer, run.id]

          def addresses?(journey) = journey.class.journey_declarer.equal?(declarer) && journey.id == run.id

          private

          def declarer = klass.journey_declarer
        end

        # A verb as it was called: `subject` is a durable class or run
        # (`Family`, `Run`), `error` what the store answers with (`with:`).
        # :reek:TooManyMethods — one method per thing the call says.
        class Call < Data.define(:verb, :kind, :subject, :at, :into, :error, :once, :times)
          def target = subject.is_a?(Class) ? Family.new(subject) : Run.new(subject)

          def run? = target.run?

          def klass = target.klass

          def label = target.label

          def durable? = klass.include?(Durable)

          def limit = once ? 1 : times

          def store_error? = error.is_a?(Class) ? error <= StoreError : error.is_a?(StoreError)

          # Two calls with one address would race for the same writes.
          def address = [target.address, kind, at, into]

          def addresses?(write) = write.kind == kind && target.addresses?(write.journey) && on?(write)

          # The call as written: `refuse_write(Podhost::FeedReconciliation,
          # at: :call_llm, into: :apply_results, times: 3)`.
          def description
            options = { at:, into: }.compact.map {|name, value| "#{name}: #{value.inspect}" }
            options << "once: true" if once
            options << "times: #{times}" if times
            "#{verb}(#{[label, *options].join(", ")})"
          end

          private

          # :reek:NilCheck — an `at:` or `into:` left out addresses every stage.
          def on?(write) = (at.nil? || write.stage == at) && (into.nil? || write.into == into)
        end

        # One armed refusal and the ledger of what it refused. Its count lasts
        # the example: a re-`find`, a job's retry and a new lodging all meet
        # the same script.
        class Script
          def initialize(call)
            @call = call
            @refusals = []
          end

          def refusals = @refusals.dup.freeze

          def fired? = @refusals.any?

          def description = @call.description

          def run? = @call.run?

          def address = @call.address

          def spent?
            limit = @call.limit
            limit ? @refusals.size >= limit : false
          end

          # Refused fewer writes than it claimed: none at all with no count.
          def short?
            limit = @call.limit
            limit ? @refusals.size < limit : @refusals.empty?
          end

          def matches?(write) = !spent? && @call.addresses?(write)

          # The error this write is refused with, recorded in the ledger.
          def strike(write) = refusal_for(write).tap { @refusals << write.refused(_1) }

          def unfired_report
            count = @refusals.size
            if count.positive?
              "#{description} refused #{count} of #{@call.limit} writes"
            else
              "#{description} never fired; no matching write reached it, and a run written under a " \
                "registry built from nothing is beyond its reach"
            end
          end

          private

          # A `StoreError` is raised as given; anything else is the cause the
          # run's haven classifies, as its store would.
          def refusal_for(write)
            return built_error if @call.store_error?

            write.haven.refusal(write.journey.class, built_error)
          end

          # A class is built afresh at each firing.
          def built_error
            error = @call.error
            error.is_a?(Class) ? error.exception("#{description} scripted refusal") : error
          end
        end
      end
    end
  end
end
