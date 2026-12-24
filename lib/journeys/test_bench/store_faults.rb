# frozen_string_literal: true

require "delegate"
require "journeys/durable"
require "journeys/haven"
require "journeys/haven_registry"
require "journeys/test_bench/store_faults/script"
require "journeys/test_bench/store_faults/vetting"
require "journeys/test_bench/store_faults/refusing_registry"
require "journeys/test_bench/store_faults/refusing_haven"
require "journeys/test_bench/store_faults/refusing_lodging"

module Journeys
  module Journey
    class TestBench
      # An example's scripted store refusals: a durable run's own write,
      # refused by its store and answered. The stage ran to its end and its
      # outcome was applied in memory; the store refused the write, the run's
      # haven classified the refusal (`StoreError`, `FaultyRecordError`,
      # `StaleStoreError`), and it escapes the drive to whoever owns retries.
      #
      # Every haven the example's registry answers is wrapped
      # (`registry_over`), so a refusal reaches a run however it was
      # reached: built, found by a job, loaded by a sweep. A write is struck
      # by the first unspent script that matches it, a run's own scripts
      # offered before its class's, each group in the order it was armed.
      #
      # One per example, driven by that example's thread alone, so it holds
      # no lock.
      #
      # :reek:BooleanParameter — `once:` is the verbs' vocabulary.
      # :reek:LongParameterList — one keyword per thing a refusal is told.
      # :reek:DataClump — `with:`, `once:` and `times:` are what every
      # refusal is told.
      class StoreFaults
        def initialize
          @scripts = []
          @wrapped = {}.compare_by_identity
          @vetting = Vetting.new(faults: self, armed: @scripts)
        end

        # Refuses the run's write at `at:`, the stage on disk, and only the one
        # moving it `into:` that stage when given.
        def refuse_write(subject, at:, with:, into: nil, once: false, times: nil)
          arm("refuse_write", :boundary, subject, at:, into:, with:, once:, times:)
        end

        # Refuses the write that ends the run, at any stage unless `at:` names one.
        def refuse_ending(subject, with:, at: nil, once: false, times: nil)
          arm("refuse_ending", :ending, subject, at:, into: nil, with:, once:, times:)
        end

        # Refuses a new run's first write, which comes before it has an id.
        def refuse_lodging(klass, with:, once: false, times: nil)
          arm("refuse_lodging", :lodging, klass, at: nil, into: nil, with:, once:, times:)
        end

        # The registry every example writes through: `registry`'s havens, each
        # wrapped.
        def registry_over(registry) = RefusingRegistry.new(registry, faults: self)

        # One wrapper per haven for the example, so a class is admitted once
        # (`Durable#journey_haven` admits per haven identity) and a nested
        # registry hands back the same wrapper.
        def refusing(haven) = @wrapped[haven] ||= RefusingHaven.new(haven, faults: self)

        # Whether `registry` writes through these faults, rather than through
        # a registry built from nothing.
        # :reek:FeatureEnvy — the answer is read off the registry.
        def reaches?(registry) = registry.is_a?(RefusingRegistry) && registry.refuses_for?(self)

        # The error the first script taking this write answers it with,
        # recorded on that script; nil when no script takes it.
        def scripted_refusal(write)
          return if @scripts.empty?

          script = offered.find { _1.matches?(write) } or return
          script.strike(write)
        end

        # The scripts that refused fewer writes than they claimed.
        def unfired = @scripts.select(&:short?)

        private

        def arm(verb, kind, subject, at:, into:, with:, once:, times:)
          call = Call.new(verb:, kind:, subject:, at:, into:, error: with, once:, times:)
          @vetting.refuse_call!(call)
          Script.new(call).tap { @scripts << _1 }
        end

        def offered
          for_runs, for_classes = @scripts.partition(&:run?)
          for_runs + for_classes
        end
      end
    end
  end
end
