# frozen_string_literal: true

module Journeys
  module Journey
    # Who is watching one journey, and what happens when a watcher breaks.
    #
    # The scope arithmetic is the interesting state: an audience holds the
    # journey's **own** listeners and is handed the ambient and per-drive sets on
    # every notification, because all three are read live — never cached across
    # drives — so an ambient swap or a listener attached mid-journey is honored on
    # the very next event. Scopes are **additive**: attaching one listener never
    # silences another, so a host's logger and a host's dashboard hook coexist
    # without either knowing about the other.
    #
    # No listener stops a drive: stopping is a property of the drive itself, a
    # named `Bound`, never a listener's decision (see ADR-0029). So `notify` is a
    # plain sequential `each`.
    #
    # **The scribe goes first and stands alone.** One listener writes the run
    # down — the persistence listener a durable journey hands in — and it
    # is not an observer: a boundary nobody recorded is not a boundary anyone
    # should be told about, so the scribe is notified before the observers and
    # its failure ends the notification. A journey nobody writes down has a
    # scribe that does nothing.
    #
    # **Every observer is isolated** (ADR-0011): each is notified through a
    # `QuarantinedListener`, so an observer's *defect* is reported and counted
    # and reaches neither the run nor the observers behind it. Order therefore
    # decides nothing about who hears about a defect — which is the point, since
    # the order is the ambient set's, and an ambient listener is the one a
    # journey never chose. What a quarantine deliberately does not answer for
    # still stops the notification where it is raised: an interruption, and the
    # `StageError` family a diagnostic told to raise belongs to
    # (`Journey::Quarantinable` draws that line).
    #
    # :reek:DataClump — the ambient and per-drive scopes are handed in on
    # every call because both are read live, never held.
    class Audience
      # An in-memory run is written down by nobody, which is a listener that
      # does nothing rather than a nil for `notify` to test for.
      NO_SCRIBE = ->(*, **) { }

      # The journey's own listeners: an array, so a host appends to it.
      attr_reader :own

      # The one listener whose failure is the run's.
      attr_reader :scribe

      def initialize(journey:, own: [], scribe: NO_SCRIBE)
        @journey = journey
        @own = own
        @scribe = scribe
      end

      def notify(event, payload, ambient:, per_drive:)
        notify_scribe(event, payload)
        listening(ambient, per_drive).each {|listener|
          QuarantinedListener.new(listener).call(event, @journey, **payload)
        }
      end

      # Whether any observer asks to see what each action writes (ADR-0041),
      # which is what makes a handover watch the action it runs. A listener
      # opts in by answering `watches_actions?` truthily; one that doesn't,
      # such as a lambda, never costs a handover the pictures.
      # :reek:ManualDispatch — opting in is the listener's own contract, as
      # `for_effect` is an enactor's.
      # :reek:FeatureEnvy — the question is each listener's to answer.
      def watching_actions?(ambient:, per_drive:)
        listening(ambient, per_drive).any? {|listener|
          listener.respond_to?(:watches_actions?) && listener.watches_actions?
        }
      end

      private

      # The scribe's own `StoreError` is in the `StageError` family and passes
      # through unwrapped, so a store failure is never relabelled a listener
      # bug. Anything else it raises is one, and a `ListenerError` — also in
      # that family, and therefore beyond the reach of a stage body's
      # `rescue StandardError`. Four of the events fire from *inside* a running
      # stage; without that wrapping, a bug in the listener that stores the run
      # would land in the stage's own rescue and get written into `#error` as
      # though the business had snagged, with a retry re-running the stage,
      # listener bug and all. Raised with no `cause`: the wrapper names the
      # caught error's class, and a tracker that walks `cause` would ship its
      # message, which can quote the row the scribe was writing.
      def notify_scribe(event, payload)
        @scribe.call(event, @journey, **payload)
      rescue StandardError => caught
        raise ListenerError.new(event:, listener: @scribe, cause: caught), cause: nil
      end

      # Read live, and wrapped fresh by `notify`: the three scopes are
      # consulted at the moment of use, so an isolated observer is one this
      # notification found rather than one the audience remembers.
      def listening(ambient, per_drive) = ambient + @own + Array(per_drive)
    end
  end
end
