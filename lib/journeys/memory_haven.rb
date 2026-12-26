# frozen_string_literal: true

require "monitor"
require "journeys/haven"

module Journeys
  module Journey
    # A haven that keeps runs in this process (ADR-0034): what a spec or a script
    # registers in a scoped registry to drive durable journeys — restores,
    # resumes, charge-once ledgers — without a database. Never registered for a
    # deployment.
    #
    # Each write keeps its own copy, and each restore takes another, so a
    # restored run is never aliased to the run that wrote it; and a version per
    # run, so a writer holding an older one loses the race with
    # `StaleStoreError` exactly as a locked row would. What it cannot stand in
    # for — SQL, unique indexes, savepoints, column types — is the ActiveRecord
    # haven's to prove against a real table. It is the `:ephemeral` capability,
    # which a deployment's haven never offers.
    # :reek:DataClump — a class and a reason are what every ending is given.
    class MemoryHaven < Haven
      # One run as this haven holds it.
      class Stored < Data.define(:declarer, :snapshot, :fields, :version, :ended_at, :written_at, :lodged_at)
        def in_flight? = snapshot.cursor != FINISHED && !snapshot.failed

        def of?(klass) = declarer == klass.journey_declarer.name

        def owned_by?(pairs) = pairs.all? {|field, value| fields[field.to_sym] == value }

        # Failed for `reason`, its members and in-flight fields gone, and the
        # first ending's moment kept.
        def ended(klass, reason:, now:)
          kept = fields.to_h {|name, value|
            declared = klass.journey_fields.fetch(name)
            [name, declared.cleared_at_ending? ? declared.initial_value : value]
          }
          with(snapshot: snapshot.with(failed: true, error: reason, members: {}, wait: nil),
               fields: kept, version: version + 1, ended_at: ended_at || now, written_at: now)
        end

        # Field names arrive as symbols or strings, and each is the field of
        # that name, so a string-keyed redaction cannot add a stray key beside
        # the field it names and leave that field as it was.
        # rubocop:disable Rails/IndexWith -- lib/journey stays free of ActiveSupport
        def redacted(klass, clear:, replace:, at:)
          cleared = clear.map(&:to_sym).to_h { [_1, klass.journey_fields.fetch(_1).initial_value] }
          with(snapshot: snapshot.with(error: nil, members: {}, enacted: EMPTY_ENACTED, wait: nil),
               fields: fields.merge(cleared, replace.transform_keys(&:to_sym)), version: version + 1,
               written_at: at)
        end
        # rubocop:enable Rails/IndexWith
      end
      private_constant :Stored

      # A snapshot's registers and members are already plain data (the capture
      # ladder's output), and fields are the journey's own values, so copying
      # the containers is what keeps one run's later writes out of another's
      # restore.
      module Copies
        module_function

        def value(held)
          case held
          when Hash   then held.to_h {|key, item| [value(key), value(item)] }
          when Array  then held.map { value(_1) }
          when String then held.dup
          else held
          end
        end

        def snapshot(held)
          held.with(log: value(held.log), error: value(held.error),
                    members: value(held.members), enacted: held.enacted.dup)
        end
      end
      private_constant :Copies

      # An id arrives as a String from a GlobalID and as an Integer from a
      # caller that holds the run; both name the same run.
      def self.key(id) = Integer(id, exception: false) || id

      def initialize
        super
        @runs = {}
        @last_id = 0
        @lock = Monitor.new
      end

      def lodge(journey) = Lodging.new(haven: self, journey:)

      # :reek:ControlParameter — answering for its one capability is the job.
      def feature(name) = (self if name == :ephemeral)

      # A run this haven does not hold is that run's own fault.
      def restore(klass, id)
        key = self.class.key(id)
        stored = @lock.synchronize { @runs[key] }
        raise FaultyRecordError, "#{Journey.class_label(klass)} #{key} is not here" unless stored

        klass.allocate.tap do |journey|
          journey.journey_restore_from(id: key, fields: Copies.value(stored.fields),
                                       snapshot: Copies.snapshot(stored.snapshot),
                                       lodging: Lodging.new(haven: self, journey:, version: stored.version))
        end
      end

      # A run nobody can restore, ended where it is stored: failed for
      # `reason`, its members and in-flight fields gone. `untouched_since`
      # leaves a run written since then alone.
      def end_unloadable(klass, id, reason:, untouched_since: nil)
        key = self.class.key(id)
        @lock.synchronize do
          stored = @runs[key]
          next 0 unless stored&.in_flight? && stored.of?(klass)
          next 0 if untouched_since && stored.written_at >= untouched_since

          @runs[key] = stored.ended(klass, reason:, now:)
          1
        end
      end

      # Every run of theirs is in hand under one lock, so none is still in
      # flight when it is done: each ends first, then gives up what the
      # redaction takes. A run ends here for `reason` whatever it held, and
      # nothing is left carrying an error to be reclassified before it goes,
      # which is what the ActiveRecord haven's stamp is for.
      # :reek:FeatureEnvy — the redaction is done to each run it holds.
      def redact(klass, owned_by:, clear:, replace:, reason:, at:)
        @lock.synchronize do
          @runs.each do |key, stored|
            next unless stored.of?(klass) && stored.owned_by?(owned_by)

            stored = stored.ended(klass, reason:, now:) if stored.in_flight?
            @runs[key] = stored.redacted(klass, clear:, replace:, at:)
          end
        end
        nil
      end

      # When the run was first stored, and never moved; nil before that.
      def lodged_at(id) = @lock.synchronize { @runs[self.class.key(id)]&.lodged_at }

      # When the run ended, stamped by its first ending and never moved.
      def ended_at(id) = @lock.synchronize { @runs.fetch(self.class.key(id)).ended_at }

      # How many runs it holds — never what they hold.
      def inspect = "#<#{self.class.name} runs: #{@lock.synchronize { @runs.size }}>"

      # Public machinery for `Lodging`: stores one run's state if the version it
      # last saw is still the current one, and answers the new version.
      # `ended_at` is the ending's moment by the run's own clock, and only the
      # first ending's.
      def store(declarer:, id:, seen:, snapshot:, fields:, ended_at: nil)
        @lock.synchronize do
          id ||= @last_id += 1
          current = @runs[id]
          raise StaleStoreError, "a newer write took run #{id}" if current && current.version != seen

          version = seen + 1
          @runs[id] = Stored.new(declarer:, snapshot: Copies.snapshot(snapshot), fields: Copies.value(fields),
                                 version:, ended_at: current&.ended_at || ended_at, written_at: now,
                                 lodged_at: current&.lodged_at || now)
          [id, version]
        end
      end

      # Public machinery for `Lodging#claim_current`: a claim is a write that
      # changes nothing, so a lodging holding an older version loses to the
      # write that took it, and one that holds on bumps the version it holds.
      def confirm_current(id, seen)
        key = self.class.key(id)
        version = seen + 1
        @lock.synchronize do
          stored = @runs.fetch(key)
          raise StaleStoreError, "a newer write took run #{id}" unless stored.version == seen

          @runs[key] = stored.with(version:, written_at: now)
        end
        version
      end

      private

      # The clock every run falls back to (`journey_concierge`).
      def now = Journey.ambient_outfit.concierge.now

      # One run's place in the haven: the version it last read or wrote. It is
      # the run's scribe store, answering the two writes `PersistenceListener`
      # makes.
      class Lodging
        def initialize(haven:, journey:, version: 0)
          @haven = haven
          @journey = journey
          @version = version
        end

        def write = store(@journey.snapshot)

        # This haven's writes are each whole already, so a refused one
        # leaves nothing to roll back.
        def write_isolated = write

        def atomically = yield

        # When the haven first stored the run.
        def lodged_at = @haven.lodged_at(@journey.id)

        # The block's work is kept only while the run is still the version
        # this lodging holds; a newer write in the meantime raises
        # `StaleStoreError`. It holds no transaction, so it proves the
        # version check, never a rollback.
        def claim_current
          result = yield
          @version = @haven.confirm_current(@journey.id, @version)
          result
        end

        # Resumability is over, so the members go, and so does every field that
        # lived only in flight — on the run in hand as well as in the store.
        def write_without_members
          @journey.journey_clear_in_flight_fields
          store(@journey.snapshot.with(members: {}), ended_at: @journey.journey_concierge.now)
        end

        def inspect = "#<#{self.class.name} version: #{@version} #{@journey.inspect}>"

        private

        def store(snapshot, ended_at: nil)
          journey = @journey
          id, @version = @haven.store(declarer: journey.class.journey_declarer.name, id: journey.id,
                                      seen: @version, snapshot:,
                                      fields: journey.journey_field_values, ended_at:)
          journey.journey_assign_id(id)
        end
      end
    end
  end
end
