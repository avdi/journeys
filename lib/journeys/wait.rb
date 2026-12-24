# frozen_string_literal: true

require "time"

module Journeys
  module Journey
    # A scheduled pause, and what would end it (ADR-0020) — as against a **snag**,
    # which is an unplanned one. The pair carries the state-model reading:
    # *snagged because something went wrong; on wait because something has
    # not happened yet.* Siblings, both meaning parked, neither meaning the
    # other.
    #
    # The wake is **flight-only**; what persists is scalars — the key that lets
    # a re-entry recognize its own standing wait, the resolved instant a job
    # backend books, and a rendered description for anyone reading the row.
    # Matchers, lambdas, IOs, and composites never touch a column, which is the
    # standing rule (ADR-0008) rather than a new one.
    class Wait
      attr_reader :wake, :wake_key, :wake_at, :description

      def self.for(wake, now:)
        new(wake:, wake_key: wake.wake_key, wake_at: wake.wake_at(now:),
            description: wake.description)
      end

      # Restored from a row: the wake itself is gone, and the stage re-states it
      # on re-entry. State round-trips, control re-derives.
      def self.restore(wake_key:, wake_at:, description:)
        new(wake: nil, wake_key:, wake_at:, description:)
      end

      def initialize(wake:, wake_key:, wake_at:, description:)
        @wake = wake
        @wake_key = wake_key
        @wake_at = wake_at
        @description = description
        freeze
      end

      # Whether this park is over. The deadline is asked first and from the
      # *stamp* rather than the wake, which is the anchor rule: a relative wake
      # resolved once at the first park does not slide on re-entry.
      # :reek:NilCheck — a non-temporal wake has no stamp, and that is a fact
      # about it rather than a missing value.
      def due?(now:)
        return true if @wake_at && now >= @wake_at

        @wake ? @wake.due?(now:) : false
      end

      # The same wake, re-stated by a re-entered stage: keep the original stamp
      # so the interval runs from where it started.
      def restated(wake) = self.class.new(wake:, wake_key:, wake_at:, description:)

      def anchors?(wake) = wake.wake_key == @wake_key

      # Mail-shaped, which is what `awaiting_mail?` reads (ADR-0019). It is a
      # question about the wake, so a restored wait answers `false` until the
      # stage it belongs to re-states its appetite on the next step.
      def awaits_mail? = @wake&.mail? || false

      # The face that crosses a process boundary: the same value with the wake
      # dropped, since a wake is control and the stage re-states it on re-entry.
      def detached = self.class.restore(wake_key:, wake_at:, description:)

      def to_data = { "wake_key" => wake_key, "wake_at" => wake_at&.iso8601, "description" => description }

      # :reek:FeatureEnvy — reading the three scalars back is what a codec is.
      # :reek:NilCheck — no row persisted and an empty one both restore to no
      # wait, in place of ActiveSupport's `blank?` (ADR-0023).
      def self.from_data(data)
        return nil if data.nil? || data.empty?

        data = data.transform_keys(&:to_s)
        stamped = data["wake_at"]
        restore(wake_key: data["wake_key"], wake_at: stamped && Time.iso8601(stamped),
                description: data["description"])
      end

      def to_s = description
    end
  end
end
