# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # What a walk's journal says the example got wrong or left loose: a
      # stand-in messaged, an archetype answering, a provision or an
      # `accompany` nothing read (a provision a transact's replay shadowed
      # among them), a passthrough with no tag, a scripted fault
      # that never fired. Read off the journal's crossings after the fact;
      # the harness decides which of them raise.
      #
      # :reek:TooManyMethods — one method per kind of finding, beside the
      # reads that decide it.
      class Findings
        # `address`/`stage` are read off the crossing the finding is about:
        # its address, or the plain key of a crossing no address names. `key`
        # is the name, as the sweep takes it; the payload is the finding's own
        # to shape.
        Finding = Data.define(:kind, :address, :stage, :payload) do
          def key = Address.parts(address).first

          def instance = Address.parts(address).last

          # As a message may print it: `:x`, `x[3]`, a String instance withheld.
          def reported = Address.reported(address)
        end

        NEED_RUNGS_FROM_PROVISION = %i[provided travelog].freeze

        # What a script said about where it fires, which the finding's
        # message explains.
        UNFIRED_DETAIL = %i[after_effect after].freeze

        # A provision some crossing read: its address, and the source it was
        # stored at when the crossing names one (a transact's does; a need's
        # ask reads whichever source holds the address).
        Reading = Data.define(:address, :source) do
          # :reek:NilCheck — a reading that names no source reads every one.
          def read?(provision)
            address.matches_exactly?(provision) && (source.nil? || source == provision.payload[:source])
          end
        end
        private_constant :Reading

        def initialize(journal) = @journal = journal

        def to_a
          stand_in_findings + archetype_findings + unread_provision_findings +
            accompany_unread_findings + untagged_passthrough_findings + fault_unfired_findings
        end

        private

        # :reek:BooleanParameter — `exact:` is the journal's own question.
        def crossings(kind:, key: nil, exact: false) = @journal.crossings(kind:, key:, exact:)

        # :reek:FeatureEnvy — reading a crossing's own address is the point.
        def finding_from(crossing, kind:, payload: {})
          Finding.new(kind:, address: crossing.exact_key, stage: crossing.stage, payload:)
        end

        # The ask of the stand-in's very address: an `x[2]` stand-in never
        # reads `x[3]`'s crossing.
        # :reek:FeatureEnvy — a crossing's own address and sequence say which.
        def need_answering(crossing)
          asks = crossings(kind: :need, key: crossing.exact_key, exact: true)
          asks.reverse_each.find {|need| need.seq < crossing.seq }
        end

        def stand_in_findings
          crossings(kind: :stand_in).map do |crossing|
            finding_from(crossing, kind: :stand_in_asked, payload: stand_in_payload(crossing))
          end
        end

        # A stand-in the ladder reached past a declined `Time` archetype is a
        # time need the spec never stated (ADR-0040), so its finding says so.
        def stand_in_payload(crossing)
          payload = { message: crossing.payload[:message] }
          declined_time?(crossing) ? payload.merge(hint: :state_time) : payload
        end

        def declined_time?(crossing) = !!need_answering(crossing)&.payload&.key?(:declined)

        def archetype_findings
          crossings(kind: :need).select {|crossing| crossing.rung == :archetype }
            .map {|crossing| finding_from(crossing, kind: :archetype_answered) }
        end

        # A provision is accounted for when an ask of its very address read
        # it, was answered by the example's own instead (a travelog body's
        # provision, which the travelog writes for every example, and most do
        # not shadow), or was struck by a fault before anything read it. Each
        # is matched exactly, so `provide(:x)` beside `provide(:x, 3)` is
        # reported when only `x[3]` was asked.
        #
        # An unread provision a transact's replay covers is reported as
        # `transact_replayed` instead: the ledger answered that address from
        # an earlier walk, which is why nothing read it (ADR-0041).
        def unread_provision_findings
          read = addresses_read_from_provision
          crossings(kind: :provision).reject {|provision| accounted_for?(provision, read) }
            .map {|provision| finding_from(provision, kind: unread_kind(provision)) }
        end

        # :reek:FeatureEnvy — a provision's own address decides.
        def unread_kind(provision)
          address = provision.exact_key
          replayed = crossings(kind: :replay, key: provision.key).any? {|replay| address.covers?(replay) }
          replayed ? :transact_replayed : :provision_unread
        end

        def accounted_for?(provision, read)
          read.any? {|reading| reading.read?(provision) } ||
            shadowed_by_example?(provision) || struck_at_ask?(provision)
        end

        # :reek:FeatureEnvy — a provision's own source and address decide.
        def shadowed_by_example?(provision)
          provision.payload[:source] == :travelog &&
            (asks_of(provision).any? {|ask| ask.rung == :provided } || handed_over_on_examples_answer?(provision))
        end

        # A transact the example answered names the example’s provision on its
        # handover, which shadows the travelog’s of the same address.
        def handed_over_on_examples_answer?(provision)
          crossings(kind: :enactment).any? do |handover|
            payload = handover.payload
            payload[:source] == :example && payload[:provision]&.matches_exactly?(provision)
          end
        end

        def asks_of(provision) = crossings(kind: :need, key: provision.exact_key, exact: true)

        # An `accompany` counts as read once a companion read of its name was
        # answered by any `accompany`, whichever scope's won. A travelog body's
        # `accompany` that an example's shadows is therefore not reported: the
        # travelog writes it for every example, and most do not shadow it.
        def accompany_unread_findings
          read = keys_read_from_accompany
          crossings(kind: :accompany).reject {|crossing| read.include?(crossing.key) }
            .map {|crossing| finding_from(crossing, kind: :accompany_unread) }
        end

        def keys_read_from_accompany
          rungs = Companions::RUNG_BY_SOURCE.values
          crossings(kind: :companion).select {|crossing| rungs.include?(crossing.rung) }.map(&:key)
        end

        # :reek:FeatureEnvy — the provision an ask read is the ask's own.
        # A transact a provision answered names it on its handover's crossing,
        # with the source it was stored at: one walk's travelog provision of
        # an address does not account for an example's provision of it.
        def addresses_read_from_provision
          asks = crossings(kind: :need).select {|crossing| NEED_RUNGS_FROM_PROVISION.include?(crossing.rung) }
          (asks + crossings(kind: :enactment)).filter_map do |crossing|
            payload = crossing.payload
            address = payload[:provision]
            Reading.new(address:, source: payload[:source]) if address
          end
        end

        def struck_at_ask?(provision)
          crossings(kind: :fault, key: provision.exact_key, exact: true)
            .any? {|fault| fault.payload[:at] == :need }
        end

        # A script counts as fired once a fault it scripted struck after it,
        # whichever address it struck, so an address scripted again after a
        # `once:` fault fired is tracked per script, and a bare script is not
        # fired by its name's instanced one.

        def fault_unfired_findings
          crossings(kind: :fault_scripted).reject {|scripted| fired?(scripted) }.map do |scripted|
            finding_from(scripted, kind: :fault_unfired, payload: scripted.payload.slice(*UNFIRED_DETAIL))
          end
        end

        # :reek:FeatureEnvy — a script's own address and sequence decide.
        def fired?(scripted)
          address = scripted.exact_key
          crossings(kind: :fault).any? do |fault|
            fault.seq > scripted.seq && address.matches_exactly?(fault.payload[:scripted])
          end
        end

        def untagged_passthrough_findings
          crossings(kind: :passthrough).select {|crossing| crossing.payload[:untagged] }
            .map {|crossing| finding_from(crossing, kind: :untagged_passthrough) }
        end
      end
    end
  end
end
