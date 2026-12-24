# frozen_string_literal: true

module Journeys
  module Journey
    # What every haven answers (ADR-0034): the mapping that persists a durable
    # journey to its row or record (ADR-0033). A haven that adds to another
    # decorates it — `DelegateClass(Journey::Haven)`, taking the haven below as
    # `haven:` — so each verb declared here is forwarded unless the decorator
    # answers it; a verb a haven family adds is declared here to reach through
    # every decorator.
    class Haven
      # One run's lodging: what the run's scribe writes through at every outcome.
      def lodge(_journey) = raise(NotImplementedError, "#{self.class} lodges no run")

      # The run stored under `id`, restored — the only road from storage back to
      # a run. A refusal escapes classified: `FaultyRecordError` for one run's
      # own fault (not there, or not readable), `StoreError` for the store's.
      def restore(_klass, _id) = raise(NotImplementedError, "#{self.class} restores no run")

      # Ends the in-flight run stored under `id` without restoring it, for a
      # run that cannot be restored: the registers record the ending for
      # `reason`, every member and in-flight field goes, and the moment it
      # ended is stamped once. `untouched_since` leaves a run something has
      # written since alone. Answers how many runs it ended, none for a run
      # that has ended already.
      # :reek:UnusedParameters — the signature is the protocol every haven answers.
      def end_unloadable(_klass, _id, reason:, untouched_since: nil)
        raise NotImplementedError, "#{self.class} ends no run"
      end

      # Redacts the stored runs of `klass` whose field holds the value
      # `owned_by` names (`{ account_id: "someone" }`). Each of those runs
      # still in flight is ended first, for `reason`; then every member, the
      # error register and the enacted ledger go, each field in `clear` returns
      # to its default, and each in `replace` takes the value given. `at` is the
      # moment of the redaction. Raises `StoreError` if a run is still in flight
      # when it is done, having redacted the rest. It reaches only what this haven
      # stores: a journey's other stores need purge paths of their own.
      # :reek:UnusedParameters — the signature is the protocol every haven answers.
      def redact(_klass, owned_by:, clear:, replace:, reason:, at:)
        raise NotImplementedError, "#{self.class} redacts no run"
      end

      # The classified error this haven answers when its store refuses to
      # store a run of `klass` with `cause` (ADR-0004), built and not raised.
      # The base classifies nothing: every refusal is the store's, naming the
      # cause's class and never what it said.
      def refusal(klass, cause, verb: "stored")
        refused_by = cause.class
        label = Journey.class_label(klass)
        StoreError.new("#{label} could not be #{verb}: #{Journey.class_label(refused_by)}")
          .tap { _1.refused_by = refused_by }
      end

      # Whether it can persist `klass`, raising `ConfigurationError` if not.
      def admit(_klass) = nil

      # The object providing a named capability — `:erasure`, `:ephemeral` — or
      # nil. A field's metadata key names the capability that reads it.
      def feature(_name) = nil

      # :reek:NilCheck — a capability not offered is nil.
      def feature?(name) = !feature(name).nil?
    end
  end
end
