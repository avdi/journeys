# frozen_string_literal: true

module Journeys
  module Journey
    # Driving a detached party to a decision (ADR-0017): **rounds**, not one
    # pass. A member can park on a wake that only a sibling will satisfy — mail
    # it has not been sent yet, a handle nobody has written to — so a single
    # sweep would report a party home that had merely not been given its turn.
    # Each round drives everyone who can still move, and the roll stays open
    # while any round changes anything.
    #
    # A round that changes nothing closes it, and whoever is still parked is
    # reported as the trouble they are: a `Trouble` whose reason is the member's
    # own `Wait`. That is the stuck report — who waits, and for what —
    # produced deterministically, which is the diagnosis a synchronous outfit can
    # give and a truly concurrent one cannot.
    #
    # Blocking is not this class's job. A member whose outfit waits has already
    # waited inside its own drive; what reaches a round parked is a member whose
    # wake nobody present can wait out.
    #
    # :reek:TooManyInstanceVariables — the party and how it is driven, plus the
    # two piles the roll sorts into and whether it is still open.
    class RollCall
      # :reek:BooleanParameter — `waits:` is the drive's own stopping condition,
      # travelling with the drive because a party is part of it.
      def initialize(party, conveyance:, children: nil, waits: true)
        @party = party
        @conveyance = conveyance
        @children = children
        @waits = waits
        @arrived = []
        @troubled = []
      end

      # The wait the owner sits out before this roll can be decided, or nil.
      # A member parked on a wake its concierge could wait out is waiting, not
      # troubled (ADR-0020): the owner waits with it, on the earliest deadline
      # in the party, and calls the roll again when that wake comes due.
      attr_reader :awaited

      def call
        parked = @party
        parked = round(parked) until parked.empty? || @stuck
        @awaited = earliest_wait(parked)
        @troubled.concat(parked.map {|child| stuck(child) }) unless @awaited
        Muster.new(arrived: @arrived, troubled: @troubled)
      end

      private

      # Every member is attempted before anything is decided, so one snag
      # cannot strand the rest of the party.
      def round(party)
        before = marks(party)
        reported = abreast(party)
        parked = party.reject.with_index {|_child, index| reported[index] }
        @stuck = parked.length == party.length && marks(parked) == before
        parked
      end

      # Whether the round is a round or a queue is the conveyance's business, not
      # this class's (ADR-0017): a synchronous one walks the party and is still
      # correct, and one that can hold several drives at once is asked to. Either
      # way every member is attempted and the answers come back in party order.
      # :reek:ManualDispatch — offering the capability is what makes it optional.
      def abreast(party)
        report = ->(child) { maybe_report(child) }
        return party.map(&report) unless @conveyance.respond_to?(:abreast)

        @conveyance.abreast(party, &report)
      end

      # A member that reached a decision is reported and released; one that is
      # parked on a wake sorts into neither pile and stays in the round.
      def maybe_report(child)
        trouble = drive(child)
        return false if trouble.equal?(WAITING)

        trouble ? @troubled << trouble : @arrived << child
        @children&.release(child)
        true
      end

      WAITING = Object.new.freeze
      private_constant :WAITING

      # One name on the roll. A child that already arrived has nothing left to
      # move; one that already failed is trouble without being driven again,
      # since it is over — which is what makes a parked rejoin resumable rather
      # than a re-run. Everything else is driven, and for a snagged child that
      # drive *is* the retry.
      #
      # A quiet `traverse!` meant *finished* until the fourth outcome (ADR-0020);
      # now it can also mean *parked on a wake*, so the drive is asked which.
      # :reek:FeatureEnvy — calling the roll is inherently about who is called.
      # :reek:DuplicateMethodCall — the two reads bracket the drive, so they are
      # deliberately different questions asked at different moments.
      def drive(child)
        return nil if child.journey_finished?
        return Trouble.new(child:, reason: child.journey_error, failed: true) if child.journey_failed?

        child.traverse!(@conveyance, wait: @waits)
        child.journey_waiting? ? WAITING : nil
      rescue StandardError => caught
        # A child that declared failure under the drive reports the reason it
        # decided, exactly as one that had already failed does above — the
        # strict drive's wrapper is how the reason travelled, not what it says.
        failed = child.journey_failed?
        Trouble.new(child:, reason: failed ? child.journey_error : caught, failed:)
      end

      def stuck(child) = Trouble.new(child:, reason: child.journey_wait, failed: false)

      # A deadline sorts ahead of a wake that names none, which sorts last.
      def earliest_wait(parked)
        waits = parked.select {|child| child.journey_attend(blocking: false) == :parked }.map(&:journey_wait)
        waits.min_by {|wait| wait.wake_at&.to_f || Float::INFINITY }
      end

      # What "anything changed" means: a member committed a stage. Arrival and
      # trouble are already changes — they leave the party — so the mark is only
      # ever compared across members who stayed parked.
      # :reek:UtilityFunction — a mark is about the member, not the roll.
      def marks(party) = party.map {|child| child.journey_log.length }
    end
  end
end
