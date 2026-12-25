# frozen_string_literal: true

require "journeys/test_bench"

# A durable run's own write, refused by its store and answered, in every kind
# of example: `refuse_write`, `refuse_ending` and `refuse_lodging`
# (`Journey::TestBench::StoreFaults`). Each example writes its durable runs
# through a registry of its own wrapping the one in place, so a refusal reaches
# a run however it was reached, armed before or after the run was found.
#
# A script that never fired, or fired fewer times than it claimed, fails the
# example that armed it as `refusal_unfired`, unless that example already
# failed, is pending, or is generated. A generated example's verdict never
# rests on its scripts, so it cannot be relied on to arm one.
module JourneyStoreFaults
  UNFIRED_MODE = :raise
  EXAMPLE_SCOPES = %i[example before_example_hook after_example_hook around_example_hook].freeze

  def refuse_write(subject, **)
    refuse_outside_an_example("refuse_write")
    journey_store_faults.refuse_write(subject, **)
  end

  def refuse_ending(subject, **)
    refuse_outside_an_example("refuse_ending")
    journey_store_faults.refuse_ending(subject, **)
  end

  def refuse_lodging(klass, **)
    refuse_outside_an_example("refuse_lodging")
    journey_store_faults.refuse_lodging(klass, **)
  end

  class << self
    def settle(example, faults)
      unfired = faults.unfired
      return unless unfired.any? && answers_for_its_scripts?(example)

      said = unfired.map { "refusal_unfired #{_1.unfired_report}" }.join("\n")
      finding = Journeys::Journey::Diagnostics::Finding.new(diagnostic: :refusal_unfired, message: said)
      Journeys::Journey::Diagnostics.complain(finding, mode: UNFIRED_MODE)
    end

    private

    def answers_for_its_scripts?(example)
      !(example.exception || example.pending? || example.skipped? || example.metadata[:generated])
    end
  end

  private

  # One per example.
  def journey_store_faults = @journey_store_faults ||= Journeys::Journey::TestBench::StoreFaults.new

  # A script armed in a group body or a before(:context) hook would outlive
  # the example that settles it.
  def refuse_outside_an_example(verb)
    return if EXAMPLE_SCOPES.include?(RSpec.current_scope)

    raise ArgumentError, "#{verb} scripted outside an example; arm a refusal in the example " \
                         "that uses it, or in a before or around hook of that example"
  end
end

RSpec.configure do |config|
  config.include JourneyStoreFaults

  # Registered at the configuration level, so it runs outside every group's
  # own around hook: a group's `with_havens`/`with_memory_havens` builds from
  # this registry (`Journey.havens.with`) and keeps refusing. The `type:
  # :journey` around hook, required before this file, runs outside it.
  config.around do |example|
    refusing = journey_store_faults.registry_over(Journeys::Journey.havens)
    Journeys::Journey.with_havens(refusing) { example.run }
  end

  config.after {|example| JourneyStoreFaults.settle(example, journey_store_faults) }
end
