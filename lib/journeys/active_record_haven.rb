# frozen_string_literal: true

require "json"
require "active_record"
require "journeys"

module Journeys
  # The haven that persists a durable journey to an ActiveRecord row (ADR-0034):
  # given the name of its record class, which it resolves on every call so a
  # code reload never leaves it holding a stale constant.
  #
  #   Journeys::Journey.havens.register "Order::Fulfillment",
  #     Journeys::ActiveRecordHaven.new(record: "Order::Fulfillment::Record")
  #
  # Each register has a column of its own, each declared field a column of its
  # name, and each persisted member a text column of its name holding JSON.
  # When a class is admitted — its first `new` or `find` — the column audit
  # holds the record's table to the declaring journey's declarations, so a
  # boot, a precompile or a fresh migration never needs the table.
  class ActiveRecordHaven < Journey::Haven
    # The persisted face of a wait (ADR-0020): scalars a scheduler selects by
    # and a human reads.
    WAKE_COLUMNS = %w[wake_key wake_at wake_description].freeze

    # The columns the haven writes a run to, or reads it back from: the
    # registers, the enacted ledger that keeps an effect from being handed over
    # twice, the lock version that makes a lost race a `StaleStoreError`, and
    # the moments a run was lodged and ended.
    HAVEN_COLUMNS = (%w[id log stage error_message abandonment_reason failed enacted
                        snapshot_schema_version lock_version ended_at created_at] + WAKE_COLUMNS).freeze

    # Adds the haven's columns to a table definition, in a migration. The
    # table's own `id` and `timestamps`, and a column for each field and
    # persisted member, are the migration's to add beside them.
    def self.columns(table)
      table.text     :log
      table.string   :stage
      table.text     :error_message
      table.string   :abandonment_reason
      table.boolean  :failed, null: false, default: false
      table.text     :enacted
      table.integer  :snapshot_schema_version
      table.integer  :lock_version, null: false, default: 0
      table.datetime :ended_at
      table.text     :wake_key
      table.datetime :wake_at
      table.text     :wake_description
      table.text     :next_leg
    end

    # Needed only by a journey that relays to another durable journey: where
    # its row names the next leg.
    NEXT_LEG_COLUMN = "next_leg"

    def initialize(record:)
      super()
      @record_name = record.to_s
    end

    def record_class = @record_name.constantize

    def lodge(journey)
      refusing(journey.class, "lodged") { Lodging.new(journey, record_class.new) }
    end

    # The only road from a row back to a run. A row that is not there, or not
    # readable, is that run's own fault (`FaultyRecordError`); anything else the
    # storage refuses is the store's.
    def restore(klass, id)
      row = record_class.find(id)
      klass.allocate.tap do |journey|
        journey.journey_restore_from(id: row.id, fields: klass.journey_fields.keys.index_with { row[_1] },
                                     snapshot: RowSnapshot.new(row, klass).snapshot,
                                     lodging: Lodging.new(journey, row))
      end
    rescue ::ActiveRecord::ActiveRecordError, *Refusal::RESTORE_FAULTS => cause
      Refusal.new(subject: "#{Journey.class_label(klass)} #{id}", verb: "restored", cause:).raise!
    end

    # The classified error for a refused write, built and not raised.
    def refusal(klass, cause, verb: "stored")
      Refusal.new(subject: Journey.class_label(klass), verb:, cause:).exception
    end

    # Admitting a class is auditing its family: raises `ConfigurationError`
    # naming everything the record's table and the declarations disagree about.
    def admit(klass)
      declarer = klass.journey_declarer
      problems = refusing(klass, "checked") { ColumnAudit.new(declarer, resolved_record).problems }
      return if problems.empty?

      raise Journey::ConfigurationError, "#{Journey.class_label(declarer)} in #{@record_name}: #{problems.join("; ")}"
    end

    private

    # A storage failure on the way to a run's first write is classified like
    # any other write's, so a retry policy sees an outage as an outage.
    def refusing(klass, doing)
      yield
    rescue ::ActiveRecord::ActiveRecordError => cause
      raise refusal(klass, cause, verb: doing), cause: nil
    end

    # The record's own class failing to load is its own error; only a name
    # that resolves to nothing is this haven misconfigured.
    def resolved_record
      record_class
    rescue NameError => missing
      raise unless missing.missing_name?(@record_name)

      raise Journey::ConfigurationError, "#{@record_name}, the record this haven was given, does not exist"
    end

    # The record opts in from its own class body: the journey it persists and
    # the log column's coding. Its class answers the questions a table of runs
    # answers from its registers alone, without loading a run.
    #
    #   class Order::Fulfillment::Record < ApplicationRecord
    #     include Journeys::ActiveRecordHaven::Record
    #     self.table_name = "order_fulfillments"
    #     persists "Order::Fulfillment"
    #   end
    module Record
      extend ActiveSupport::Concern

      included do
        serialize :log, coder: JSON
      end

      class_methods do
        # The durable journey this record persists, by name, so a code reload
        # never pins a stale class.
        def persists(journey_name) = @journey_persisted_name = journey_name.to_s

        def journey_persisted_name = @journey_persisted_name

        # The rows whose loaded runs answer `over?` false. A run yet to reach
        # its first boundary has no stage and is still in flight — and `<>` is
        # never true of NULL, so the missing stage is named outright.
        def journey_in_flight
          stage = arel_table[:stage]
          where(stage.eq(nil).or(stage.not_eq(Journey::FINISHED.to_s))).where(failed: [false, nil])
        end

        # The rows `journey_in_flight` refuses: a finished cursor or a failed
        # mark. Together the two hold every row once.
        def journey_ended
          where(arel_table[:stage].eq(Journey::FINISHED.to_s).or(arel_table[:failed].eq(true)))
        end

        # The parked runs whose wake has come, for a sweep that books the jobs
        # a lost queue never ran.
        def journey_due_to_wake(now = Journey.ambient_outfit.concierge.now) = journey_in_flight.where(wake_at: ..now)
      end
    end

    # How a durable family's declarations line up with its record's table,
    # read off its declaring journey.
    class ColumnAudit
      def initialize(declarer, record_class)
        @declarer = declarer
        @record_class = record_class
      end

      def problems = [unlinked, missing_required, uncolumned, register_collisions].compact

      private

      def columns = @record_class.column_names

      def field_columns = @declarer.journey_fields.keys.map(&:to_s)

      def persisted_members
        @declarer.journey_snapshot_members.select {|_name, member| member.persist? }.keys.map(&:to_s)
      end

      def unlinked
        named = @record_class.try(:journey_persisted_name)
        declarer = @declarer.name
        "the record persists #{named.inspect}, not #{declarer.inspect}" unless named == declarer
      end

      def missing_required = problem("missing columns the haven needs", HAVEN_COLUMNS - columns)

      def uncolumned = problem("declared with no column", (field_columns | persisted_members) - columns)

      def register_collisions = problem("fields named for columns the haven writes", field_columns & [*HAVEN_COLUMNS, NEXT_LEG_COLUMN])

      def problem(label, names) = ("#{label}: #{names.join(", ")}" if names.any?)
    end
    private_constant :ColumnAudit

    # A read or write the store refused, told the way ADR-0004 tells it: a
    # lost race (`StaleStoreError`), one row's own fault (`FaultyRecordError`),
    # or the store refusing every row (`StoreError`). The error names what was
    # refused and the class of what refused it, never what that said, and
    # carries no cause: a database's or a parser's message can quote the row.
    Refusal = Data.define(:subject, :verb, :cause) do
      def error_class
        case cause
        when ::ActiveRecord::StaleObjectError then Journey::StaleStoreError
        when *self.class::RECORD_FAULTS, *self.class::RESTORE_FAULTS then Journey::FaultyRecordError
        else Journey::StoreError
        end
      end

      # Ruby's exception protocol, so `raise refusal, cause: nil` raises it.
      def exception(*)
        refused_by = cause.class
        error_class.new("#{subject} could not be #{verb}: #{Journey.class_label(refused_by)}")
          .tap { _1.refused_by = refused_by }
      end

      # Called from inside the caller's `rescue`, where Ruby would chain the
      # cause on; `cause: nil` is what keeps it off.
      def raise! = raise(exception, cause: nil)
    end

    class Refusal
      ENCODING_FAULTS = [::JSON::GeneratorError, ::JSON::NestingError].freeze

      # What one row can refuse on its own account while the store takes every
      # other: its validations, a callback aborting its save, the values it
      # holds.
      RECORD_FAULTS = [
        ::ActiveRecord::RecordInvalid, ::ActiveRecord::RecordNotSaved,
        ::ActiveRecord::RecordNotUnique, ::ActiveRecord::InvalidForeignKey,
        ::ActiveRecord::ValueTooLong, ::ActiveRecord::RangeError,
        ::ActiveRecord::SerializationTypeMismatch, *ENCODING_FAULTS
      ].freeze

      # What reading one row back into a run can refuse on that row's account:
      # a row that is not there, a column that does not parse, and a snapshot
      # stamped with a version the class has no bridge from.
      RESTORE_FAULTS = [::ActiveRecord::RecordNotFound, ::JSON::ParserError,
                        Journey::SnapshotVersionMismatch].freeze
    end
    private_constant :Refusal

    # A run as its row holds it, lifted into the shape every restore path
    # takes: the registers, the ledger, and each persisted member's column
    # parsed but not yet decoded, so a registered upcaster runs over them
    # before any is set.
    class RowSnapshot
      def initialize(row, klass)
        @row = row
        @klass = klass
      end

      def snapshot
        row = @row
        Journey::Snapshot.new(cursor: row.stage.presence&.to_sym, log: row.log || [], error: stored_error,
                              failed: row.failed || false, members: stored_members,
                              version: row.snapshot_schema_version || 1, enacted: parsed(row.enacted),
                              wait: stored_wait, next_leg: stored_next_leg)
      end

      private

      # The reason column only ever held a Symbol the run ended on, so it
      # comes back as one; anything else, prose included, stays a String.
      def stored_error = @row.abandonment_reason.presence&.to_sym || @row.error_message.presence

      # :reek:NilCheck — a nil column is a member this row never held.
      def stored_members
        persisted = @klass.journey_snapshot_members.select {|_name, member| member.persist? }.keys
        persisted.to_h {|name| [name, @row[name]] }.compact.transform_values { JSON.parse(_1) }
      end

      def stored_wait
        key = @row.wake_key.presence
        key && Journey::Wait.restore(wake_key: key, wake_at: @row.wake_at, description: @row.wake_description)
      end

      def stored_next_leg = (parsed(@row[NEXT_LEG_COLUMN]) if @row.has_attribute?(NEXT_LEG_COLUMN))

      def parsed(raw) = raw.presence && JSON.parse(raw)
    end
    private_constant :RowSnapshot

    # One run's row, written at every boundary: its registers, its members and
    # its declared fields, all read off `#snapshot` — the same versioned value
    # a cross-process resume reads back. It is the run's scribe store,
    # answering the writes `PersistenceListener` makes.
    class Lodging
      def initialize(journey, row)
        @journey = journey
        @row = row
      end

      def write
        snapshot = @journey.snapshot
        registers(snapshot)
        snapshot.members.each {|name, captured| @row[name] = encoded(captured) }
        save
      end

      # One write in a savepoint of its own, so a refusal — the unique index a
      # claim rides on, say — rolls back alone and leaves an enclosing
      # transaction usable.
      def write_isolated = @row.class.transaction(requires_new: true) { write }

      # One transaction for the writes of the block, which reaches every row on
      # this record's connection.
      def atomically(&) = @row.class.transaction(requires_new: true, &)

      # When the haven first stored the run: its row's creation.
      def lodged_at = @row.created_at

      # The block's writes commit only while this row is still the version the
      # lodging holds: the touch after them fails the optimistic lock if an
      # ending or another writer moved the row, and the savepoint takes the
      # block's writes with it. A claim that holds bumps the version this row
      # carries, so the next boundary write is not stale.
      def claim_current
        @row.class.transaction(requires_new: true) { yield.tap { @row.touch } }
      rescue ::ActiveRecord::StaleObjectError
        raise_moved
      rescue ::ActiveRecord::ActiveRecordError => cause
        raise_moved unless still_held?
        Refusal.new(subject: run_label, verb: "written under its claim", cause:).raise!
      end

      # Resumability is over: every member column goes, and so does every
      # field that lived only in flight, cleared on the run first so the run
      # and its row agree about what it still carries.
      def write_without_members
        @journey.journey_clear_in_flight_fields
        registers(@journey.snapshot)
        member_columns.each { @row[_1] = nil }
        @row.ended_at ||= @journey.journey_concierge.now
        save
      end

      def inspect = "#<#{self.class.name} #{@journey.inspect}>"

      private

      def registers(snapshot)
        @row.assign_attributes(
          log: snapshot.log.to_a, stage: snapshot.cursor.to_s, failed: snapshot.failed,
          error_message:, abandonment_reason:, enacted: encoded(snapshot.enacted.to_data),
          snapshot_schema_version: snapshot.version, **wake_registers(snapshot.wait)
        )
        name_next_leg(snapshot.next_leg)
      end

      def name_next_leg(named)
        return unless named
        return @row[NEXT_LEG_COLUMN] = encoded(named) if @row.has_attribute?(NEXT_LEG_COLUMN)

        raise Journey::ConfigurationError,
              "#{Journey.class_label(@journey.class)} relays to #{named.first}, and #{@row.class.table_name} has no " \
              "#{NEXT_LEG_COLUMN} column to name it in; add a text column of that name"
      end

      # Cleared when the run is no longer parked, since a stale deadline reads
      # as a run still waiting.
      def wake_registers(parked)
        { wake_key: parked&.wake_key, wake_at: parked&.wake_at, wake_description: parked&.description }
      end

      # The snapshot carries the error in captured form, the right shape for a
      # resume and the wrong one for a column a human reads, so the message is
      # read from the live register. It holds names, never contents, unless
      # the journey's class opts out (`error_message_as_trouble_reference?`):
      # error prose can quote what the run was working on.
      # :reek:NilCheck — the shapes the error register may hold are the point.
      def error_message
        error = @journey.journey_error
        return if error.nil?
        return error.to_s if reason?(error)
        return Journey.trouble_reference(error) if
          Journey.trouble_reference_only?(@journey) || Journey.interpreter_quoted?(error)

        error.is_a?(Exception) ? error.message : error.to_s
      end

      # The Symbol an ended run ended on, in a column of its own, so a host
      # tells a reason from prose and a restored run reads the Symbol back.
      def abandonment_reason
        error = @journey.journey_error
        error.to_s if @journey.journey_failed? && reason?(error)
      end

      def reason?(error) = error.is_a?(Symbol) && Journey.nameable_reason?(error)

      def member_columns = @journey.class.journey_snapshot_members.keys.map(&:to_s) & @row.class.column_names

      # A value the encoder cannot represent is that row's fault, and the
      # generator's own error quotes part of it, so it escapes classified.
      def encoded(value)
        JSON.generate(value)
      rescue *Refusal::ENCODING_FAULTS => cause
        refuse(cause)
      end

      # A store failure is infrastructure, not a business outcome: it leaves
      # the row at the prior boundary and escapes classified, so the caller
      # that owns retries can decide (ADR-0004). A row refused this way is
      # left dirty, holding the value it refused.
      def save
        @row.assign_attributes(@journey.journey_field_values)
        @row.save!
        @journey.journey_assign_id(@row.id)
      rescue ::ActiveRecord::ActiveRecordError, *Refusal::ENCODING_FAULTS => cause
        refuse(cause)
      end

      def refuse(cause) = Refusal.new(subject: Journey.class_label(@journey.class), verb: "stored", cause:).raise!

      def run_label = "#{Journey.class_label(@journey.class)} #{@row.id}"

      def raise_moved
        raise Journey::StaleStoreError, "#{run_label} was moved while its claim was held", cause: nil
      end

      # Asked after the savepoint rolled back, of the version the lodging
      # still holds. A store that cannot answer leaves the refusal as it gave
      # it.
      def still_held?
        @row.class.unscoped.exists?(id: @row.id, lock_version: @row.lock_version)
      rescue ::ActiveRecord::ActiveRecordError
        true
      end
    end
    private_constant :Lodging
  end
end
