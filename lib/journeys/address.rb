# frozen_string_literal: true

module Journeys
  module Journey
    # "This one, of that kind" (ADR-0038): a name, and optionally the instance
    # that says which one. Written `name[instance]`, as in
    # `roll[3f2b8c1e-9d4a-4e7b-a6c5-0b1d2e3f4a5b]`, `a_merge[two_contested]` or
    # `store_canonical_item[4711]`, and every address round-trips through that
    # spelling.
    #
    # An instance *names*; it never carries content. A domain id is an
    # instance; an episode's title or a listener's name never is. The grammar can't tell
    # the two apart, so a caller must never build an instance from payload
    # text — the written form is what the journal and failure messages print.
    # A refusal describes a refused name, or a String or Symbol instance, by
    # its class and length alone, so a misused one never reaches an error
    # message.
    #
    # A Symbol instance becomes a frozen String. Equality includes the kind, so
    # a need and an effect spelled alike are different addresses.
    #
    # :reek:NilCheck — a nil instance is the bare name.
    # :reek:TooManyMethods — the grammar's checks and the forms a message
    # may print are one value's.
    # :reek:TooManyConstants — the grammar's patterns, rules and types.
    class Address < Data.define(:name, :instance)
      NAME = /\A[a-z_][a-z0-9_]*\z/
      INSTANCE_TYPES = [String, Integer, Symbol].freeze
      WRITTEN = /\A(?<name>[^\[\]]*)(?:\[(?<instance>[^\[\]]*)\])?\z/
      ALL_DIGITS = /\A[0-9]+\z/
      CANONICAL_INTEGER = /\A[1-9][0-9]*\z/
      STRING_RULES = [
        [/\A\z/, "a String instance may not be empty"],
        [ALL_DIGITS, "a String instance may not be all digits; pass an Integer"],
        [/[\[\]]|[[:space:]]/, "an instance may not contain [, ] or whitespace"],
        [/[[:cntrl:]]|\p{Cf}/, "an instance may not contain control or invisible formatting characters"],
      ].freeze

      # The one conversion (ADR-0027): a bare name, a name and an instance, or
      # one written address. A single Symbol is always a bare name, never
      # parsed. An address passes through only if it is already this kind.
      def self.coerce(*args)
        case args
        in [Address => address] then admitted(address)
        in [Symbol => name] then new(name:)
        in [String => written] then parse(written)
        in [Symbol | String, nil]
          raise ArgumentError, "#{kind}.coerce: an instance may not be nil; omit it for the bare name"
        in [Symbol | String => name, instance] then new(name:, instance:)
        else
          raise ArgumentError, "#{kind}.coerce takes a name, a name and an instance, " \
                               "or one written address \"name[instance]\" (got #{shape_of(args)})"
        end
      end

      # An address, or a plain key, as `[name, instance]`. A plain key is a
      # bare name, unchecked against the grammar, because the bench's stores
      # also hold companion and excursion keys that no address need spell.
      def self.parts(key) = key.is_a?(Address) ? [key.name, key.instance] : [key.to_sym, nil]

      # What a message may print for an address or a plain key.
      def self.reported(key) = key.is_a?(Address) ? key.reported : key.to_sym.inspect

      def self.kind = Journey.demodulize(name)

      # Whether `key` is the address of a fresh ask; a plain key never is.
      def self.minted?(key) = key.is_a?(Address) && key.minted?

      def self.withheld(text) = "a #{text.class} of #{text.length} characters"

      private_class_method def self.shape_of(args)
        args.empty? ? "no arguments" : args.map(&:class).join(", ")
      end

      # :reek:ManualDispatch — the kind is the question; another kind is refused, not converted.
      private_class_method def self.admitted(address)
        return address if address.is_a?(self)

        raise ArgumentError,
              "#{kind}.coerce: #{address.class.kind} #{address.name.inspect} is not of kind #{kind}"
      end

      private_class_method def self.parse(written)
        refuse_written("a written address must be validly encoded", written) unless written.valid_encoding?
        match = WRITTEN.match(written) or
          refuse_written("the String is not a written address; write name or name[instance]", written)

        new(name: match[:name], instance: written_instance(match[:instance]))
      end

      # Whether a written all-digit instance must be the one spelling `to_s`
      # would print for a positive Integer, and reads back as that Integer.
      private_class_method def self.canonical_digits? = true

      # Digits read back as an Integer, and only in the one spelling `to_s`
      # would print, so an accepted string is exactly the address's own.
      private_class_method def self.written_instance(text)
        return text unless canonical_digits? && text&.match?(ALL_DIGITS)
        unless text.match?(CANONICAL_INTEGER)
          refuse_written("an all-digit instance is a positive Integer written without leading zeros", text)
        end

        Integer(text, 10)
      end

      private_class_method def self.refuse_written(rule, text)
        raise(ArgumentError, "#{kind}: #{rule} (got #{withheld(text)})")
      end

      # The one place a value is checked, so `new`, `[]`, `with` and `coerce`
      # all run the same rules: the name first, then the instance.
      def initialize(name:, instance: nil)
        name = normalized_name(name)
        super(name:, instance: normalized_instance(name, instance))
      end

      # Answered true only by the address a minter named (`Need.minted`).
      def minted? = false

      def to_s = written_with(instance)

      # Whether this address answers for `other`, anything with a name and an
      # instance (an address, or a journal crossing): a bare address answers
      # for every instance of its name, an instanced one for that instance.
      def covers?(other) = name == other.name && (instance.nil? || instance == other.instance)

      # Whether `other` is this very address, so a bare address matches only
      # a bare one. The kind is not compared.
      def matches_exactly?(other) = name == other.name && instance == other.instance

      # The address as a production-path message may print it. A String
      # instance can be listener metadata, such as a feed GUID, and such a
      # message can reach an error reporter, so it is described by length.
      def reported = instance.nil? ? name.inspect : printed

      # The address as the test bench prints it: written, with a String
      # instance described by length, as `reported` describes one.
      def printed = written_with(reported_instance)

      # Inspected as printed, so a failure message that inspects an address
      # (an RSpec diff, a matcher description) never shows a String instance.
      def inspect = "#<#{self.class.kind} #{printed}>"

      def pretty_print(printer) = printer.text(inspect)

      # The call an example writes for this address, as a message may print
      # it: `fail_at(:x)`, `fail_at(:x, 3)`, `fail_at(:x, 3, after_effect: true)`.
      def reported_call(verb, option = nil)
        "#{verb}(#{[name.inspect, *reported_instance, *option].join(', ')})"
      end

      private

      def written_with(shown) = shown.nil? ? name.to_s : "#{name}[#{shown}]"

      def reported_instance
        case instance
        when nil, Integer then instance
        else "<#{self.class.withheld(instance)}>"
        end
      end

      def normalized_name(name)
        symbol = symbol_from(name)
        unless symbol.match?(NAME)
          refuse_name(name, "a name is lowercase snake_case, like :transcript_completion")
        end
        symbol
      end

      def symbol_from(name)
        case name
        when Symbol then name
        when String
          refuse_name(name, "a name must be validly encoded") unless name.valid_encoding?
          name.to_sym
        else refuse_name(name, "a name is a Symbol or a String")
        end
      end

      def normalized_instance(name, instance)
        case instance
        when nil then nil
        when Integer then integer_instance(name, instance)
        when *INSTANCE_TYPES then written_string(name, instance)
        else refuse(name, "an instance is a positive Integer, a String, or a Symbol " \
                          "(got an instance of #{instance.class})")
        end
      end

      # A kind with its own rule for Integer instances overrides this.
      def integer_instance(name, integer)
        return integer if integer.positive?

        refuse(name, "an Integer instance is positive (got #{integer})")
      end

      # Stored deduplicated and frozen: the value is only shallowly frozen, and
      # a caller mutating the String it passed would change a Hash key's hash.
      def written_string(name, given)
        text = given.to_s
        rule = broken_string_rule(text)
        refuse(name, "#{rule} (got #{self.class.withheld(given)})") if rule
        -text
      end

      # :reek:UtilityFunction — the rules are the class's grammar, so asking
      # them needs nothing from the instance.
      #
      # Encoding comes first, because no pattern can match an invalid String.
      def broken_string_rule(text)
        return "an instance must be validly encoded" unless text.valid_encoding?

        STRING_RULES.find {|pattern, _rule| text.match?(pattern) }&.last
      end

      # A refused name is described, never echoed: a caller that built one
      # from payload text would otherwise put that text in the message.
      def refuse_name(name, rule)
        raise ArgumentError, "#{self.class.kind}: #{rule} (got #{described(name)})"
      end

      def described(name)
        case name
        when Symbol, String then self.class.withheld(name)
        else "an instance of #{name.class}"
        end
      end

      def refuse(name, rule) = raise(ArgumentError, "#{self.class.kind} #{name.inspect}: #{rule}")
    end

    # The address of a need. One built by `Need.minted` is the address of a
    # fresh ask (ADR-0038): its instance came from the outfit's minter, never
    # from the asker. That is provenance of this object, not identity: a
    # minted `now[3]` equals, hashes with and prints as the `now[3]` a spec
    # writes; `with(changes)`, the written form and `to_h` drop it. The
    # written form is an address's serialization: an unminted Need survives
    # a Marshal round-trip, and a minted one, which is never marshaled,
    # raises `FrozenError`.
    class Need < Address
      # The one door to a minted address; `FreshAsk` is its production
      # caller. Checked as `coerce` checks a name and an instance, so a
      # minter's nil is refused rather than read as the bare name.
      def self.minted(name, instance) = new(**coerce(name, instance).to_h, minted: true)

      # Only a minted address carries the ivar, so an unminted one is the
      # plain value it always was.
      # :reek:BooleanParameter :reek:ControlParameter — `minted` is a
      # recorded fact, kept as the ivar's presence.
      def initialize(name:, instance: nil, minted: false)
        @minted = true if minted
        super(name:, instance:)
      end

      def minted? = instance_variable_defined?(:@minted)
    end

    # One handover (ADR-0038). Its instance is the handover's key in the
    # enacted ledger (ADR-0006): the `unique_by:` discriminator as the ledger
    # writes it, read back as an Integer when it is a String spelling a
    # positive integer the way `to_s` prints it, so two handovers are the same
    # Effect exactly when the ledger would elide the second. ADR-0038 holds no
    # discriminator to the instance grammar, so neither is an Effect's
    # instance held to it; one containing `[` or `]` is addressed with the
    # two-argument form, never the written one.
    #
    # :reek:NilCheck — a nil instance is the bare name.
    class Effect < Address
      # A written instance is read as the ledger reads any other, by
      # `#ledger_instance`, so its digits answer to no rule of their own.
      private_class_method def self.canonical_digits? = false

      private

      def normalized_instance(name, instance)
        case instance
        when nil then nil
        when *INSTANCE_TYPES then ledger_instance(instance.to_s)
        else refuse(name, "an effect's instance is a unique_by: discriminator, a String, Integer " \
                          "or Symbol (got an instance of #{instance.class})")
        end
      end

      # :reek:FeatureEnvy — the ledger's own spelling, asked of the key alone.
      def ledger_instance(key)
        key.valid_encoding? && key.match?(CANONICAL_INTEGER) ? Integer(key, 10) : -key
      end
    end

    # A point in a walk. Its instance names a scenario, so a number there is
    # always a mistake.
    class Checkpoint < Address
      private

      def integer_instance(name, integer)
        refuse(name, "a checkpoint's instance names a scenario, never a number (got #{integer})")
      end
    end
  end
end
