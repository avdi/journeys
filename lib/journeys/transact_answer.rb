# frozen_string_literal: true

module Journeys
  module Journey
    # What a `transact` may answer, its receipt (ADR-0041), and how a receipt
    # is recorded with its handover and read back. A receipt records an
    # attempt, so it is small: an id or a count, an outcome tag, or a small
    # report built only of those. `as:` (or `to:`) names one of the three, and
    # anything else is refused where it is declared.
    #
    # The type resolves through `Archetype.for` (ADR-0024), as every type a
    # declaration names does: a receipt is a member of that archetype — a
    # `Data` report's own `to_archetype` can narrow it, and must answer `===`
    # for any instance of the report, nil members included — and which types
    # a transact may answer is a policy over it.
    #
    # Each kind checks a value both when the effect answers it and when the
    # record hands it back, and encodes it into something JSON round-trips
    # unchanged, so a record in memory equals the one restored from its row.
    # Decoding is total: data of a shape the kind never encodes decodes to
    # nil, which no kind admits.
    module TransactAnswer
      # A 64-bit signed integer, the widest id or count a column holds.
      INTEGER_RANGE = (-(2**63)...(2**63))

      # An outcome tag, `:ended` or `:contended`: never text turned into a Symbol.
      TAG = /\A[a-z][a-z0-9_]{0,31}\z/

      # `spelling` is the word the declaration wrote, `as` or `to`, which the
      # refusal repeats.
      def self.for(type, name:, spelling: :as)
        archetype = Archetype.for(type)
        return IntegerAnswer.new(archetype) if type == Integer
        return SymbolAnswer.new(archetype) if type == Symbol
        return ReportAnswer.new(archetype, type) if type.is_a?(Class) && type < Data

        raise ArgumentError, refusal(type, name, spelling)
      end

      def self.integer?(value) = value.is_a?(Integer) && INTEGER_RANGE.cover?(value)

      private_class_method def self.refusal(type, name, spelling)
        "transact #{name.inspect}: #{spelling}: #{type.inspect} is no answer type. An answer is the " \
          "receipt of an attempt, so it is small: answer an Integer, a Symbol, or a Data report of " \
          "Integers and flags (ADR-0041)"
      end

      # A kind admits what its archetype admits, and of that only what the
      # kind's own policy does. Each kind answers the four hooks below.
      class Kind
        def initialize(archetype) = @archetype = archetype

        # The policy goes first: it is class-checked, so the archetype only ever
        # judges a value of the declared kind.
        def admits?(value) = admitted?(value) && @archetype === value

        def admitted?(_value) = raise(NotImplementedError, "#{self.class} must answer admitted?(value)")

        def encode(_value) = raise(NotImplementedError, "#{self.class} must answer encode(value)")

        def decode(_data) = raise(NotImplementedError, "#{self.class} must answer decode(data)")

        def describe = raise(NotImplementedError, "#{self.class} must answer describe")
      end

      # An id or a count.
      class IntegerAnswer < Kind
        def admitted?(value) = TransactAnswer.integer?(value)

        def encode(value) = value

        def decode(data) = data

        def describe = "an Integer"
      end

      # An outcome tag. Its String form is what JSON keeps.
      class SymbolAnswer < Kind
        def admitted?(value) = value.is_a?(Symbol) && value.match?(TAG)

        def encode(value) = value.to_s

        def decode(data) = (data.to_sym if data.is_a?(String) && data.match?(TAG))

        def describe = "a Symbol tag"
      end

      # A small report: an instance of exactly the declared `Data` class whose
      # every member is an Integer, a flag, or nil. Nothing nests, so its size
      # is its member count.
      class ReportAnswer < Kind
        def initialize(archetype, type)
          super(archetype)
          @type = type
        end

        def admitted?(value) = value.instance_of?(@type) && value.to_h.values.all? {|member| scalar?(member) }

        def encode(value) = value.to_h.transform_keys(&:to_s)

        def decode(data) = (@type.new(**data) if data.is_a?(Hash) && keys_of(data) == members)

        def describe = "a #{@type} of Integers and flags"

        private

        def members = @type.members.sort

        def keys_of(data)
          keys = data.keys
          keys.all?(String) ? keys.map(&:to_sym).sort : []
        end

        def scalar?(member) = [true, false, nil].include?(member) || TransactAnswer.integer?(member)
      end
    end
  end
end
