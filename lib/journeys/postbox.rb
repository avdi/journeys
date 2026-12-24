# frozen_string_literal: true

module Journeys
  module Journey
    # A journey's seat at the courier (ADR-0019). Needs ask the world, enactments
    # tell it, **mail is journeys talking to each other**; the courier is the
    # Outfit's mail component, a handle is the opaque token that names a journey
    # for delivery and grants exactly one right, to post, and everything that
    # handle is party to is this object's: the freight rule every post passes,
    # the claim that settles with its stage, the deputy a blocked parent leaves
    # behind, and the close that announces what nobody claimed.
    #
    # Taking the seat is the state, and it is what makes those rules one
    # object's rather than a `return unless @journey_handle` repeated at every
    # one of them. A journey nobody has ever addressed is `unseated?`: it has
    # nothing to settle, cover, or close, and asking the courier would be the
    # very act of taking a seat.
    #
    # The courier is asked for per call rather than held, because the outfit in
    # effect is derived per drive (ADR-0013) and a postbox that cached one would
    # outlive the drive that chose it.
    class Postbox
      def initialize(journey:) = @journey = journey

      # Minted on first ask. A parent that detaches a child may ask the child
      # for its handle and hand it to a sibling — which is the whole of the
      # addressing story, and needs no verb of its own.
      def handle = @handle ||= courier.handle_for(@journey)

      # Fire-and-forget, and it returns `nil` always — the same bright line
      # `enact` holds (ADR-0006): if a stage wants an answer, it receives one.
      # There is no `post!`, because there is nothing to bypass: the courier
      # *is* the operation (ADR-0007), and mail without the seam is not the same
      # operation, it is nothing.
      def post(mail, to:)
        guard_freight(mail)
        courier.post(mail, to:)
        mail_class = mail.class
        if courier.closed?(to)
          notify(:mail_unclaimed, handle: to, mail_class:)
        else
          notify(:mail_posted, to:, mail_class:)
        end
        nil
      end

      # Claims one matching piece, or parks until one arrives (ADR-0019).
      # Readiness is asked *first*, so the claim only runs where it will
      # succeed and a park consumes nothing; on re-entry the stage re-runs
      # from the top and claims then. The claim is provisional until this
      # stage commits, which is what keeps a stage that receives and then
      # snags from consuming mail its own retry would wait forever for.
      def claim(matching:)
        journey = @journey
        wake = Wake.mail(matching:, courier:, handle:)
        notify(:mail_awaited, matching: wake.description) unless wake.due?(now: journey.journey_concierge.now)
        journey.wait(on: wake)
        courier.claim(matching:, by: handle)
      end

      # While a parent is blocked driving a child, the child checks the parent's
      # mail: it is doing the parent's work in its stead, and senders holding the
      # parent's handle never learn that anyone else answered (ADR-0019). A parent
      # nobody has ever addressed has no mail to cover, so it takes no seat to
      # find that out.
      # The deputy is asked for its own handle only inside the seat check,
      # because asking would seat *it*: a parent nobody has ever addressed
      # covers no mail, and neither journey should take a seat to establish it.
      def deputize(deputy)
        with_seat {|seat| courier.deputize(deputy.journey_handle, principal: seat) }
      end

      def relieve(deputy) = with_seat { courier.relieve(deputy.journey_handle) }

      # Settles what this step claimed: committed with the stage, returned to the
      # queue on every other outcome — a snag, a failure, and a wait, which is
      # the one where nothing went wrong (ADR-0004).
      def settle(committed:)
        with_seat do |seat|
          settled = courier.settle(by: seat, committed:)
          next unless committed

          settled.each do |claim|
            notify(:mail_received, mail_class: claim.mail.class, matching: claim.matching)
          end
        end
      end

      # The run is over: the handle stops being a delivery target, and anything
      # still held — including whatever this attempt had provisionally
      # claimed and not yet committed — is unclaimed: held and announced
      # rather than silently dropped, which is where this framework does
      # better than a dead pid (ADR-0019). `settle(committed: false)` first is
      # what makes that true even for a stage that claimed mail and then
      # closed the handle out from under itself (`abandon!` on itself, ADR-0003):
      # without it, a claim still staged at the moment of closing never makes
      # it back into the queue `courier.close` reads, and is lost with no
      # event. Calling it here rather than trusting every caller to settle
      # first is what keeps that true regardless of how `close` is reached;
      # a caller that already settled (the ordinary commit/fail paths, via
      # `Attempt#apply`) finds nothing left to settle the second time.
      def close
        settle(committed: false)
        with_seat do |seat|
          courier.close(seat).each do |mail|
            notify(:mail_unclaimed, handle: seat, mail_class: mail.class)
          end
        end
      end

      private

      # Every rule above is about a seat this journey has taken. One it never
      # took is why the four of them do nothing rather than mint a handle to
      # discover they have nothing to do.
      def with_seat = @handle ? yield(@handle) : nil

      def courier = @journey.journey_courier

      def notify(event, **payload) = @journey.journey_notify(event, **payload)

      # The freight rule (ADR-0019), and it is ADR-0008's enforcement arm:
      # identifiers, never payloads. An ActiveRecord instance is not shareable, a
      # lazy relation is not shareable, an open IO is not shareable — so the rule
      # mechanically forbids mailing live records and forces ids across.
      # Auto-copy is deliberately not offered: a transparent copy would convert a
      # sender's aliasing bug into a heisen-difference between inline and ractor
      # outfits, which is the one divergence the lockstep promise forbids. The
      # raise is the teaching tool: **mail is a value.**
      # :reek:UtilityFunction — the freight rule is kept where the
      # framework's own `post` chokepoint is.
      def guard_freight(mail)
        return if Ractor.shareable?(mail)

        raise UnpostableMail,
              "#{mail.class} is not Ractor.shareable? and cannot be posted; mail is a value"
      end
    end
  end
end
