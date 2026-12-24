# frozen_string_literal: true

module Journeys
  module Journey
    # The standard listener (ADR-0011): maps machinery events onto an injected
    # telemetry adapter under the exact names and levels dashboards already
    # read.
    #
    # Every event carries the run's join key (`journey_identity`), so an incident
    # report and this stream name the run the same way and can be joined on it.
    # Identity, not the whole reference: the reference's cursor names the
    # successor stage after a commit, which would contradict the `stage:` of the
    # very event a reader reaches for first.
    #
    # `source:` is this listener, because these are its events — a stage body
    # emits only its own domain events. So the two attributes answer two
    # questions everywhere: which mechanism spoke, and which run it spoke about.
    #
    # `MAPPED_EVENTS` is the whole of it. Every other listener event —
    # stage_started, need_resolved, effect_enacted, effect_elided,
    # transact_replayed, excursion_started/ended/rejoined and the mail
    # events — is listener-layer with other consumers in mind (verification, a future OTel span tree) rather
    # than a documented telemetry shape to preserve. A mapping added for one
    # of them names the keys it emits, never splatting a payload (ADR-0011).
    # Need events in particular stay unmapped: `need_resolved`'s `address:`
    # carries a domain id, so a mapping of it would name `need:` and never
    # emit `address:`.
    #
    # Facade-free (ADR-0023): the adapter is handed in at construction; this
    # class never reaches for `Podhost.telemetry` itself. The instance
    # installed as the ambient default (the outfit seed's listeners) is rebuilt fresh on every notification so it
    # always targets whatever `Podhost.telemetry` currently resolves
    # to — a fiber-local override (e.g. a test's fake adapter) swapped in
    # after wiring still takes effect immediately.
    #
    # Elision (ADR-0011): configured with what *not* to say, since a payload
    # value can carry episode-derived content. `muted_stages:` drops every
    # event for a stage outright; `redacted_keys:` replaces a payload key's
    # value with `:redacted`; `level_threshold:` drops events below it.
    # Default is privacy-first: `error:` (a snag's plain, possibly
    # domain-shaped error value, per ADR-0003) and `waiting_for:` (a wait's
    # description, which is `Wake.describe_matching`'s reading of the matcher,
    # so a wait for mail from one correspondent names them) are both redacted
    # by default. A subscriber's store is one no purge reaches, and `wake_at:`
    # beside it says when the run expects to move without saying whom it is
    # waiting on. `exception:` is an Exception, not a generic payload value —
    # needed for its backtrace — and is never touched by elision. It is
    # `Journey.reportable`: never the `cause` a subscriber's tracker would
    # otherwise walk and ship, and only its class label, never its message,
    # unless the journey opts out with `error_message_as_trouble_reference? =
    # false`. A child's snag is told by the child's own declaration.
    # :reek:BooleanParameter — `handled:` mirrors the Telemetry mixin's own emit shape.
    # :reek:DataClump — journey:/payload pairs are the event-mapping methods' shared shape.
    class TelemetryListener
      LEVELS = { debug: 0, info: 1, warn: 2, error: 3 }.freeze
      private_constant :LEVELS

      # What an ending is worth at the level a subscriber filters on: a caller's
      # own doing or a withdrawn mandate is news, a run that ran out of retries
      # is a warning, and only a defect is an error.
      FAMILY_LEVELS = { client: :info, cancelled: :info, transient: :warn, defect: :error }.freeze
      private_constant :FAMILY_LEVELS

      MAPPED_EVENTS = %i[stage_committed journey_finished stage_snagged stage_waiting
                         journey_failed journey_abandoned].freeze
      private_constant :MAPPED_EVENTS

      def initialize(telemetry:, muted_stages: [], redacted_keys: %i[error waiting_for],
                     level_threshold: :debug)
        @telemetry = telemetry
        @muted_stages = muted_stages.map(&:to_sym)
        @redacted_keys = redacted_keys.map(&:to_sym)
        @level_threshold = LEVELS.fetch(level_threshold)
      end

      def call(event, journey, **payload)
        return unless MAPPED_EVENTS.include?(event)

        __send__(event, journey, payload)
      end

      private

      def stage_committed(journey,
                          payload)
        emit(journey, "journey.stage_completed", level: :debug, **payload)
      end

      def journey_finished(journey, _payload) = emit(journey, "journey.finished", level: :info)

      def stage_snagged(journey, payload)
        stage = payload[:stage]
        error = payload[:error]
        if error.is_a?(Exception)
          emit(journey, "journey.errored", level: :warn, stage:,
exception: Journey.reportable(error, journey:), handled: true)
        else
          emit(journey, "journey.errored", level: :warn, stage:, error:)
        end
      end

      # A wait is the journey working as designed, so it reports at :info
      # rather than the :warn a snag earns (ADR-0020).
      # :reek:FeatureEnvy — the payload is what a wait has to report.
      def stage_waiting(journey, payload)
        wait = payload[:wait]
        emit(journey, "journey.waiting", level: :info, stage: payload[:stage],
                                         waiting_for: wait&.description, wake_at: wait&.wake_at)
      end

      # A declared reason is vocabulary a report can count by; any other error
      # value may be prose, so only a reason the application vouches for is named.
      # :reek:FeatureEnvy — the payload is what a failure has to report.
      def journey_failed(journey, payload)
        error  = payload[:error]
        family = Journey.family_of(error)
        emit(journey, "journey.failed", level: FAMILY_LEVELS.fetch(family), family:,
                                        stage: payload[:stage], **named_reason(error))
      end

      # Terminality declared from outside a running stage, or from inside one
      # that calls `abandon!` on itself, is counted the same way a declared
      # `fail!`/`fail_on` ending is: same shape, same family lookup, so "cost
      # per ending, by reason" answers from one pair of events whether `fail!`
      # or `abandon!` ended the run. `stage:` names the cursor the run was
      # standing on when it ended — the stage that was running, for a
      # mid-stage `abandon!`, and the stage that would have run next for one
      # declared from outside flight — the same way `journey_failed` and
      # `stage_waiting` name theirs.
      # :reek:FeatureEnvy — the payload is what an ending has to report.
      def journey_abandoned(journey, payload)
        reason = payload[:reason]
        family = Journey.family_of(reason)
        emit(journey, "journey.abandoned", level: FAMILY_LEVELS.fetch(family), family:,
                                            stage: payload[:stage], **named_reason(reason))
      end

      # :reek:UtilityFunction — reads the value it is handed.
      def named_reason(error)
        error.is_a?(Symbol) && Journey.nameable_reason?(error) ? { reason: error.to_s } : {}
      end

      def emit(journey, name, level:, exception: nil, handled: true, **attrs)
        return if muted?(attrs[:stage])
        return if LEVELS.fetch(level) < @level_threshold

        payload = redact(attrs)
        @telemetry.emit(name, level:, exception:, handled:,
                        source: Journey.class_label(self.class),
                        **subject_for(journey, payload), **Journey.root_for(payload), **payload)
      end

      # A payload that names a run names the one the event is about; ours would
      # only contradict it. No mapped event does today, and a stage's payload
      # comes from further away than this class.
      def subject_for(journey, payload) = payload.key?(:journey) ? {} : Journey.identity_of(journey)

      def muted?(stage) = stage && @muted_stages.include?(stage)

      def redact(attrs)
        attrs.to_h {|key, value| [key, @redacted_keys.include?(key) ? :redacted : value] }
      end
    end
  end
end
