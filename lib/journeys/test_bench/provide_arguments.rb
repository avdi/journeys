# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # What `provide` was told (ADR-0038): one address and a block, or
      # `name: value` pairs. Both forms check their names against the
      # address grammar. A block is handed the journey, so a block naming a
      # second positional parameter, which would never receive anything, is
      # refused; the instance is chosen by providing for it.
      class ProvideArguments
        # `block` for the block form; `value` for one pair.
        Entry = Data.define(:need, :block, :value) do
          # The address and what the scout's provisioner stores for it: the
          # block, or the value, which it calls with the journey if callable.
          def for_scout = [need, block || value]

          # The address and what the standing provisions store for it: the
          # block, or a lambda answering the value verbatim, even a callable one.
          def for_standing
            standing = value
            [need, block || ->(_journey) { standing }]
          end

          # A block naming a positional parameter computes its answer from the
          # journey; a keyword would receive nothing.
          def journey_taking? = block ? DefaultArity.of(block).positional_count.positive? : false
        end

        def self.entries(*address, **pairs, &block) = new(address, pairs, block).entries

        def initialize(address, pairs, block)
          @address = address
          @pairs = pairs
          @block = block
        end

        def entries
          addressed = @address.any?
          refuse_names_with_pairs! if addressed && @pairs.any?
          if @block then [block_entry]
          elsif addressed then refuse_address_without_block!
          else pair_entries
          end
        end

        private

        def pair_entries = @pairs.map {|name, value| Entry.new(need: Need.coerce(name), block: nil, value:) }

        def block_entry
          refuse_instance_receiving_block!
          Entry.new(need: Need.coerce(*@address), block: @block, value: nil)
        end

        def refuse_names_with_pairs!
          raise ArgumentError,
                "provide(…) { … } defines one address; give each its own provide, or use the pairs form"
        end

        def refuse_address_without_block!
          need = Need.coerce(*@address)
          raise ArgumentError,
                "provide(#{need.reported}) takes a block: provide(#{need.name.inspect}, id) { … }"
        end

        # A splat is allowed: it asks for nothing it would go without.
        def refuse_instance_receiving_block!
          return if named_positional_count <= 1

          raise ArgumentError,
                "a provide block receives the journey; answer one instance with provide(:x, id) { … }"
        end

        def named_positional_count
          @block.parameters(lambda: true).count {|kind, _name| kind in :req | :opt }
        end
      end
    end
  end
end
