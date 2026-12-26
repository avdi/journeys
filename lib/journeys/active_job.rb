# frozen_string_literal: true

require "active_job"
require "journeys"

module Journeys
  # Drives a durable journey on a queue: finds the persisted run by id and
  # drives it as far as it will go. The run's scribe keeps its row current at
  # each boundary, so no trailing save is needed here.
  #
  # Delivery is at-least-once, so a duplicate may find the run at rest; the
  # `over?` check makes that a quiet no-op.
  class JourneyJob < ::ActiveJob::Base
    # `perform_later` must answer for the enqueue itself: deferred to a
    # transaction's commit it answers truthy and is dropped on rollback, a
    # refused launch no caller could see.
    self.enqueue_after_transaction_commit = false

    # Losing a concurrent write is a re-read (ADR-0004): the retried job finds
    # a fresh row, and exits if the winner finished the run.
    retry_on Journey::StaleStoreError, wait: :polynomially_longer, attempts: 3

    # A parked run frees the worker: the drive stops where it would wait, and
    # a wait with a deadline is booked for it. A snag raises, so the queue's
    # own retry is what drives the run again; a declared failure is at rest,
    # and its row says why.
    #
    # A run that relayed (ADR-0016) is over, and the drive went on to its
    # next leg. What is left to do is the next leg's, under its own name: a
    # job for the previous leg would find it over and stop.
    def perform(journey_class_name, journey_id)
      journey = journey_class_name.constantize.find(journey_id)
      return if journey.over?

      journey.traverse(wait: false)
      last = journey.journey_last_leg
      last.equal?(journey) ? settle(last) : hand_on(last)
    end

    private

    def settle(run)
      return book(run) if run.journey_waiting?

      run.journey_raise_error if run.journey_snagged?
    end

    # A wait with no deadline — mail, say — is resumed by whoever launches the
    # run again.
    def book(run)
      wake_at = run.journey_wait.wake_at
      self.class.set(wait_until: wake_at).perform_later(run.class.name, run.id) if wake_at
    end

    # A snagged next leg is given a job of its own at once: this job's retry
    # would ask for the previous leg again.
    def hand_on(next_leg)
      return book(next_leg) if next_leg.journey_waiting?

      self.class.perform_later(next_leg.class.name, next_leg.id) if next_leg.journey_snagged?
    end
  end

  # The launch strategy that hands a durable journey to ActiveJob. The run is
  # lodged before this is called (`Durable#launch`), so it has an id to
  # enqueue.
  #
  #   Journeys::Journey.default_launch_strategy = Journeys::ActiveJobLaunchStrategy.new
  class ActiveJobLaunchStrategy
    def initialize(job: JourneyJob) = @job = job

    # A run handed here is the job's to retry.
    def queues? = true

    # A `JourneyError` is the run's own answer, raised by an adapter that
    # performs inside `perform_later`; it is not the queue failing. The
    # failure is named by class in the refusal and kept as its cause: a queue
    # backend's own prose is where a connection string surfaces.
    def call(journey)
      enqueue(journey)
    rescue Journey::JourneyError, Journey::LaunchRefused
      raise
    rescue StandardError => unreachable
      raise Journey::LaunchRefused.for(journey, cause: unreachable), cause: unreachable
    end

    private

    # `perform_later` answers `false` two ways, and the block is where they
    # are told apart: the job it yields carries `enqueue_error` when the
    # adapter reported one, and nothing when a `before_enqueue` aborted.
    def enqueue(journey)
      reported = nil
      return if @job.perform_later(journey.class.name, journey.id) {|job| reported = job.enqueue_error }
      raise reported if reported

      raise Journey::LaunchRefused.for(journey, reason: "a before_enqueue callback aborted it")
    end
  end
end
