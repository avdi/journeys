# frozen_string_literal: true

module Journeys
  module Journey
    # The `enacted` register (ADR-0006): what this run handed over, and when.
    #
    # A ledger rather than a set of names (ADR-0006) — a persisted run is the
    # cheapest place to answer "when did this effect actually leave?", since
    # telemetry frequently lives in another system and correlating against it
    # after the fact is the harder problem.
    #
    # Entries sit at one of two levels. An effect handed over once per run
    # occupies the **name** level (`record`/`include?`/`at`); an effect declared
    # `unique_by:` occupies the **entry** level, one entry per discriminator
    # (`record_entry`/`entry?`/`entry_at`), so a per-item effect says which item
    # rather than only that some item was handled. Names, discriminators, and
    # times are all plain scalars: the ledger rides the Snapshot into a JSON
    # column, so nothing here may need a codec to round-trip (ADR-0006).
    #
    # A `transact`'s entry also holds the answer the effect gave, already
    # encoded by its declared type (ADR-0041), at either level
    # (`record_answered`/`answered?`/`answer`). On the row an entry is its bare
    # time, or `[time, answer]` once it was answered.
    #
    # An entry is never rewritten. A repeated handover under a name already in
    # the ledger keeps the first departure time — a ledger records what
    # happened, not what happened most recently.
    #
    # :reek:DataClump — (name, discriminator) is what addresses one entry.
    # :reek:TooManyMethods — two addressing levels (name, entry) over one store,
    # plus the serialization the register's persistence needs.
    class EnactedLedger
      # The internal key for a handover that declared no discriminator. Not a
      # String, so it can never collide with one a `unique_by:` produced.
      WHOLE = Object.new
      private_constant :WHOLE

      # One handover: when it left, and what it answered, if it was a
      # `transact` whose answer was recorded. No admitted answer is nil.
      Entry = Data.define(:at, :answer) do
        # A handover with no answer recorded.
        def self.departed(at) = new(at:, answer: nil)

        # The row's form: the bare time, or the time and the answer.
        def self.restored(data)
          at, answer = data.is_a?(Array) ? data : [data, nil]
          new(at:, answer:)
        end

        # :reek:NilCheck — no admitted answer is nil, so nil is "none recorded".
        def answered? = !answer.nil?

        def to_data = answered? ? [at, answer] : at
      end
      private_constant :Entry

      # Accepts every shape the register has persisted in: a Hash of
      # `name => time` (name level), `name => {discriminator => time}` (entry
      # level), either with `[time, answer]` in place of a time, and the
      # pre-ledger Array of bare names, which restores as handovers with no
      # time — still a true statement about what the run did, which is why
      # widening the register needed no upcaster.
      # :reek:NilCheck — no register persisted and an empty one restore the
      # same empty ledger, in place of ActiveSupport's `blank?` (ADR-0023).
      def self.from_data(data)
        return new if data.nil? || data.empty?

        case data
        when EnactedLedger then data.dup
        when Hash            then new(data.to_h {|name, entries| [name.to_s, restored_entries(entries)] })
        else from_names(data)
        end
      end

      private_class_method def self.from_names(names) = new(Array(names).to_h {|name| [name.to_s, untimed] })

      private_class_method def self.untimed = { WHOLE => Entry.departed(nil) }

      private_class_method def self.restored_entries(entries)
        return { WHOLE => Entry.restored(entries) } unless entries.is_a?(Hash)

        entries.to_h {|discriminator, entry| [discriminator.to_s, Entry.restored(entry)] }
      end

      def initialize(entries = {}) = @entries = entries

      def record(name, at:) = write(name, WHOLE, Entry.departed(at))

      def record_entry(name, discriminator, at:) = write(name, discriminator.to_s, Entry.departed(at))

      # A `transact`'s handover and its encoded answer; a nil discriminator is
      # the name level.
      def record_answered(name, discriminator, answer:, at:)
        write(name, slot(discriminator), Entry.new(at:, answer:))
      end

      # True once anything has been handed over under this name, whatever its
      # discriminator — which is what `guaranteed:` asks and what a stage
      # guarding a once-per-run effect asks.
      def include?(name) = entries_for(name).any?

      def entry?(name, discriminator) = entries_for(name).key?(discriminator.to_s)

      # Whether this very address was handed over: the name level for a nil
      # discriminator, never some entry under the name.
      def left?(name, discriminator) = entries_for(name).key?(slot(discriminator))

      def answered?(name, discriminator) = !!entries_for(name)[slot(discriminator)]&.answered?

      # The encoded answer recorded at this address, or nil if none was.
      def answer(name, discriminator) = entries_for(name)[slot(discriminator)]&.answer

      # The encoded answer of every answered entry under this name, at either
      # level, in no promised order: the row's JSON keeps none. An entry with
      # no answer recorded holds none to give.
      def answers_under(name) = entries_for(name).values.select(&:answered?).map(&:answer)

      # The time an undiscriminated handover left, or — for an effect with
      # discriminators — the time it first left under any of them, which is the
      # honest answer to "when did this effect start happening?"
      def at(name) = entries_for(name).values.first&.at

      def entry_at(name, discriminator) = entries_for(name)[discriminator.to_s]&.at

      # How many discriminated handovers went out under this name.
      def entry_count(name) = entries_for(name).except(WHOLE).size

      def names = @entries.keys

      def empty? = @entries.empty?

      def to_data = @entries.to_h {|name, entries| [name, rendered(entries)] }

      # :reek:FeatureEnvy :reek:ManualDispatch — equality against an
      # arbitrary other is inherently about what other answers, and the
      # `respond_to?` guard is a plain Ruby stand-in for ActiveSupport's
      # `try` (ADR-0023).
      def ==(other) = other.respond_to?(:to_data) && to_data == other.to_data

      protected

      def detached_entries = @entries.transform_values(&:dup)

      private

      def write(name, key, entry)
        entries = (@entries[name.to_s] ||= {})
        entries[key] = entry unless entries.key?(key)
        self
      end

      # :reek:NilCheck — a nil discriminator is the name level, as in `Handover`.
      def slot(discriminator) = discriminator.nil? ? WHOLE : discriminator.to_s

      def entries_for(name) = @entries.fetch(name.to_s, {})

      # A name-level entry persists as its bare time, or `[time, answer]` once
      # answered, so the common case reads as name => when in the column a
      # reporting query lands on.
      def rendered(entries)
        return entries[WHOLE].to_data if entries.keys == [WHOLE]

        entries.except(WHOLE).transform_values(&:to_data)
      end

      def initialize_copy(other)
        super
        @entries = other.detached_entries
      end
    end
  end
end
