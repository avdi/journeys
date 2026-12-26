# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # One ordered record of everything that crossed a walk's seams: kind,
      # key, the rung that answered (needs, companions and enactments), the
      # stage the journey stood on, and the payload.
      #
      # A crossing's `key` is always a name; an addressed crossing (a need's
      # ask, or an enactment's handover) also carries its `instance`, and
      # prints as `name[instance]` (`written`). A bare key read back matches every
      # instance of its name (`CrossingQuery`). The sweep is told names only.
      #
      # The bench never prints a String instance: it may be episode metadata,
      # such as a Message-ID, so `written` describes one by its class and
      # length (`Address#printed`), and matching reads the address itself
      # (`exact_key`, `instance`), never the printed form.
      #
      # Crossings arrive two ways. The **listener half** (`call`) is what the
      # journal is installed as, on the outfit's listener list, and it
      # translates the ordinary journey events it needs — `stage_started`/
      # `stage_committed` (to keep `stage` current), the mail events,
      # excursion drives, and a transact's replay. The **direct half** is
      # written by collaborators that know things no listener payload
      # carries: the ladder (which rung answered a need, a canned excursion),
      # the scout's companions (which rung answered a companion, and each
      # `accompany`), the enactor (whether a handover ran or was intercepted,
      # and its filed payload), a stand-in (that it was messaged), the
      # scout's scripted faults (each script, and each crossing a fault
      # struck), and the walk's own verbs (`passthrough`, `post`).
      #
      # A child journey's crossings land in this same journal, tagged with the
      # child's class and the parent's stage, because the journal is a
      # listener on an outfit the child derives from (ADR-0013).
      #
      # The journal holds values; it is never written to a file.
      #
      # :reek:TooManyMethods — a reader per thing a matcher, the failure
      # appendix, or the sweep asks the journal for.
      class Journal
        # `key` is always a plain name, the one thing the sweep reads;
        # `address` is the address a crossing was recorded under, when it
        # was recorded under one (a need's ask, or an enactment's handover),
        # and nil for a plain key.
        Crossing = Data.define(:kind, :key, :address, :rung, :stage, :payload, :seq) do
          def initialize(address: nil, **) = super

          def name = key

          def instance = address&.instance

          def written = address ? address.printed : key.to_s

          # The key that finds this very crossing's address again.
          def exact_key = address || key
        end

        HAND_WAVE_RUNGS = %i[stand_in archetype].freeze

        def initialize
          @crossings = []
          @stage = nil
          @seq = 0
        end

        attr_reader :stage

        # ── The listener half ─────────────────────────────────────────────

        # :reek:ControlParameter — the event name is what dispatches.
        def call(event, journey, **payload)
          case event
          when :stage_started, :stage_committed then @stage = payload[:stage]
          when :excursion_started then record_excursion_started(journey, payload)
          when :mail_received then record_mail_received(payload)
          when :mail_posted then record_mail_posted(payload)
          when :mail_awaited then record(kind: :wait, payload: payload.slice(:matching))
          when :transact_replayed then record_replay(payload)
          end
        end

        # ── The direct half (machinery every writer above uses) ───────────

        def record(kind:, key: nil, rung: nil, payload: {})
          @seq += 1
          name, = key && Address.parts(key)
          address = key if key.is_a?(Address)
          crossing = Crossing.new(kind:, key: name, address:, rung:, stage: @stage, payload:, seq: @seq)
          @crossings << crossing
          crossing
        end

        # `StandIn#method_missing`'s own call, named for what it is rather
        # than for the generic `record` it rides.
        def stand_in_asked(key, message, path: [])
          record(kind: :stand_in, key:, payload: { message:, path: })
        end

        # ── Reading it back ───────────────────────────────────────────────

        # :reek:BooleanParameter — `exact:` asks for that very address
        # (`CrossingQuery`).
        def crossings(kind: nil, key: nil, exact: false)
          query = CrossingQuery.new(kind:, key:, exact:)
          @crossings.select {|crossing| query.admits?(crossing) }
        end

        # A need's String key is its written address, `"x[3]"`.
        def needs(key) = crossings(kind: :need, key: address_key(Need, key))

        def needed(key) = needs(key).last

        def needed_exactly(key) = crossings(kind: :need, key: address_key(Need, key), exact: true).last

        # The last ask of each address a key covers, in the order each was
        # first asked.
        # :reek:FeatureEnvy — grouping crossings by their own address is the job.
        def last_needed_per_address(key)
          needs(key).group_by {|crossing| [crossing.key, crossing.instance] }.values.map(&:last)
        end

        # An enactment's String key is its written address, `"x[4711]"`.
        def enacted(key) = crossings(kind: :enactment, key: address_key(Effect, key))

        def excursed(key) = crossings(kind: :excursion, key:).last

        # The asks of a transact the ledger answered, by its address.
        def replayed(key) = crossings(kind: :replay, key: address_key(Effect, key))

        def trials = crossings(kind: :trial)

        # The needs this trial met with a stand-in or an archetype rather than a
        # real answer — every :need crossing since the previous trial concluded,
        # by sequence rather than stage tag, since a child's own hand-waves
        # during this trial (driven under the same shut walk, via an excursion)
        # count against the parent's stage they were driven from, same as the
        # journal already does for every other crossing kind.
        def hand_waved_in(trial)
          ceiling = trial.seq
          floor = trials.reverse.find {|other| other.seq < ceiling }&.seq || 0
          crossings(kind: :need).select {|crossing| hand_wave_in_window?(crossing, floor, ceiling) }
            .map(&:key).uniq
        end

        def emitted(name) = crossings(kind: :emit, key: name)

        def received(matching = nil) = filtered_mail(:mail_in, matching)

        # A journey's own post (`:mail_posted`, the class only — the courier's
        # own notify carries no more) and the example's own (`:mail_out`, the
        # actual mail — `Scout#post` holds it directly) are kept as two
        # distinct crossing kinds, never merged into one: they are different
        # claims about who did the posting, and `have_posted_mail` reading
        # both is not the same as the journal forgetting which was which.
        def posted(matching = nil)
          filtered_mail(:mail_out,
                        matching) + filtered_mail(:mail_posted, matching)
        end

        # :reek:FeatureEnvy — reducing crossings to their [address, message]
        # pairs is the job.
        def stand_ins_asked
          crossings(kind: :stand_in).map {|crossing| [crossing.written, crossing.payload[:message]] }
        end

        def findings = Findings.new(self).to_a

        private

        # A String key is an address written in `address_class`'s grammar; any
        # other key passes as given.
        def address_key(address_class, key) = key.is_a?(String) ? address_class.coerce(key) : key

        def hand_wave_in_window?(crossing, floor, ceiling)
          crossing.seq.between?(floor + 1, ceiling) && HAND_WAVE_RUNGS.include?(crossing.rung)
        end

        # :reek:FeatureEnvy — unwrapping the event's own payload is the job.
        def record_excursion_started(_journey, payload)
          record(kind: :excursion, key: payload[:address], rung: :drove,
                 payload: payload.slice(:child, :args, :kwargs))
        end

        # A transact the ledger answered: its address, never the answer.
        # :reek:FeatureEnvy — unwrapping the event's own payload is the job.
        def record_replay(payload)
          record(kind: :replay, key: Effect.new(name: payload[:effect], instance: payload[:discriminator]))
        end

        def record_mail_received(payload)
          record(kind: :mail_in, payload: payload.slice(:mail_class, :matching))
        end

        # A journey's own post, from `Postbox#post`'s own `notify` — the
        # recipient and the class, the most `Postbox` ever hands a listener;
        # unlike `:mail_out` (the example's own `post`, holding the mail
        # itself), there is no fuller payload to carry.
        def record_mail_posted(payload)
          record(kind: :mail_posted, payload: payload.slice(:to, :mail_class))
        end

        # `:mail_out` crossings carry the actual mail (the walk's own `post`
        # writes them, holding the value directly); `:mail_in` crossings carry
        # only what `:mail_received` reports — the class and the appetite it
        # matched — since the courier hands the claimed mail back inside the
        # journey, not through a listener payload.
        def filtered_mail(kind, matching)
          list = crossings(kind:)
          return list unless matching

          list.select {|crossing| mail_matches?(crossing, matching) }
        end

        # :reek:FeatureEnvy — a mail crossing's own shape is what decides its
        # value: the walk's own post carries it, a claim's listener event
        # only ever carries its class.
        def mail_matches?(crossing, matching)
          payload = crossing.payload
          return matching === payload[:mail] if payload.key?(:mail)

          mail_class_matches?(payload[:mail_class], matching)
        end

        # A received crossing never holds the mail itself (only its class),
        # so matching a Class/Module against it is ancestry, not `===` — a
        # Class is never `===` its own instances' class, only its instances.
        # Any other matcher (a lambda, an Archetype) still tests `===`
        # against the class, which is the best a class-only payload can offer.
        def mail_class_matches?(mail_class, matching)
          return mail_class <= matching if matching.is_a?(Module)

          matching === mail_class
        end
      end
    end
  end
end
