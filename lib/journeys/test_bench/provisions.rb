# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # A bench's own layer of last resort: standing answers a caller
      # lines up ahead of any scout, read through two protocols. `[]` and
      # `for_need` are the provisioner protocol a bare, un-retraced journey
      # reads directly — an unprovided address fails loudly rather than
      # resolving to nothing. `answers?`/`resolve` are the registry protocol
      # a scout's own ladder consults as its last rung, so a provision made
      # before a scout existed still answers that scout.
      #
      # An entry is for an address or for a name (`ProvisionTable`); a name's
      # entry serves every instance. `resolve` memoizes per **asked**
      # address, not per scout (unlike `Registry`): a value, or a block that
      # takes no journey, is computed once per address, and every scout this
      # bench ever drives sees the same value, which is what lets a second
      # `retrace` on one example keep seeing the first scout's own fake. A
      # block that takes the journey is computed from the asking scout's
      # journey, so it is memoized per address, scout, and journey. A bare ask
      # and an instanced one served by the same name entry get separate values.
      # A minted ask, the only kind a fresh provision (`provide_fresh`)
      # answers, is never memoized.
      class Provisions
        # What answers one entry's asks, and the memo its answers are kept in.
        Entry = Data.define(:provision, :memo) do
          def answer(key, journey:) = provision.answer(key, journey:)

          def resolve(key, scout)
            memo.answer_for(key, scout) {|journey| answer(key, journey:) }
          end
        end
        private_constant :Entry

        def initialize(journey: -> { })
          @journey = journey
          @shared = ProvisionMemos::Shared.new
          @per_scout = ProvisionMemos::PerScout.new(journey)
          @table = ProvisionTable.new
        end

        # Every entry is stored as a lambda, standing values included — a
        # pairs-form value that happens to itself respond to `#call` (a
        # `Method` object provided as a collaborator, say) must come back
        # verbatim, never invoked, so `[]` cannot tell entries apart by
        # sniffing the value; it must never have to. A new entry drops what
        # was memoized for its name, so a later read sees it.
        def provide(*address, **pairs, &block)
          ProvideArguments.entries(*address, **pairs, &block).each do |entry|
            need, callable = entry.for_standing
            store(need, Provided.new(callable), entry.journey_taking? ? @per_scout : @shared)
          end
        end

        # A name's `FreshProvision` (ADR-0040). It answers minted asks only,
        # which no memo keeps, so every ask, from any scout, is answered anew.
        def provide_fresh(need, provision) = store(need, provision, @shared)

        def for_need(need) = self[need]

        # A plain key is read as a bare name without the address grammar: an
        # excursion asks here under a name it synthesized, and rescues the
        # UnmetNeed.
        def [](key)
          match = @table.match(key) or raise UnmetNeed, unmet_need_message(key)
          match.value.answer(key, journey: @journey.call)
        end

        def answers?(key) = @table.answers?(key)

        # A provision is handed the asking scout's journey, or the bench's
        # own while that scout has none yet, unless its memo already keeps an
        # answer for the ask.
        def resolve(key, scout) = registered(key).resolve(key, scout)

        private

        def store(need, provision, memo)
          @table.store(need, Entry.new(provision:, memo:))
          name = need.name
          [@shared, @per_scout].each {|kept| kept.forget(name) }
        end

        def registered(key)
          match = @table.match(key) or raise ProvisionTable.unanswered(key)

          match.value
        end

        # :reek:DuplicateMethodCall — the name is inspected twice because the
        # message names it twice: what was missing, and the call that supplies it.
        def unmet_need_message(key)
          name, instance = Address.parts(key)
          by_address = instance ? "provide(#{name.inspect}, id) { ... } or " : ""
          "no test provision for #{Address.reported(key)}; " \
            "#{by_address}provide(#{name.inspect}) { ... } before the example drives it"
        end
      end
    end
  end
end
