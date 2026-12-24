# frozen_string_literal: true

module Journeys
  module Journey
    # The terms one drive runs under (ADR-0025), and the request object the
    # driving verbs are spelt over: which conveyance walks the journey, the
    # outfit the walk runs under (ADR-0013), whether it may wait, who is watching
    # for its duration, and the bounds it stops at — the `to:`/`through:` this
    # call site named, and any standing bound the journey itself carries
    # (ADR-0029).
    #
    # The four are one object because a drive settles them together and in an
    # order that matters — the outfit is installed before the journey is asked
    # whether it may be driven at all, and a `to:`/`through:` target is validated
    # eagerly, before any stage runs, so a typo'd name raises rather than quietly
    # traversing to completion.
    #
    # The drive-scoped registers a *child* reads — whether waiting is allowed,
    # and the per-drive listeners — stay on the journey, because they travel with
    # the drive into everything it drives (ADR-0017).
    # :reek:TooManyInstanceVariables — a drive's terms are what it holds.
    class Drive
      # :reek:BooleanParameter — `wait:` names one of two drive styles, and the
      # blocking one is the default a caller omits.
      # :reek:LongParameterList — the call site's own keywords, unpacked.
      def initialize(journey:, conveyance: nil, to: nil, through: nil, outfit: nil,
                     listeners: nil, wait: true, kit: {})
        @journey = journey
        @conveyance = conveyance
        @to = to
        @through = through
        @outfit = outfit
        @listeners = listeners
        @wait = wait
        @kit = kit
      end

      # The whole walk, or as much of it as its bounds allow.
      def run
        prepare
        bounds = stopping_bounds
        return steer(bounds) if bounds.any?

        picked_conveyance.call(@journey) {|_stage| nil }
      end

      # One stage under the same terms — `continue`'s half of the surface.
      def step
        prepare
        @journey.journey_do_stage
      end

      private

      def prepare
        journey = @journey
        journey.journey_drive_terms(listeners: @listeners, wait: @wait)
        install_outfit
        journey.journey_guard_disposability
      end

      # Installs the outfit this drive runs under (ADR-0013): the one it was
      # handed, or the one already in effect derived by whichever reserved
      # keywords the call site named. A drive that named neither leaves the
      # journey's outfit alone, so a bare drive keeps reading the ambient one
      # live.
      # :reek:NilCheck — a drive that named no outfit is the common case.
      def install_outfit
        journey = @journey
        handed = @outfit
        changes = declared_changes
        return journey.journey_outfit = handed if changes.empty? && handed

        journey.journey_outfit = (handed || journey.journey_outfit).with(**resolved(changes)) if
          changes.any?
      end

      def declared_changes
        kit = @kit
        unknown = kit.keys - OUTFIT_KEYWORDS
        raise ArgumentError, "unknown keyword: #{unknown.map(&:inspect).join(', ')}" if unknown.any?

        kit.compact
      end

      # A Symbol names a registered conveyance; everything else in a kit is taken
      # as the thing itself.
      def resolved(changes)
        conveyance = changes[:conveyance]
        return changes unless conveyance

        changes.merge(conveyance: Journey.conveyance(conveyance))
      end

      def picked_conveyance
        named = @conveyance
        named ? Journey.conveyance(named) : @journey.journey_conveyance
      end

      # The bounds this drive stops at: the `to:`/`through:` this call site
      # named, and any standing bound the journey itself carries
      # (`Journey#journey_bound`, ADR-0029) — empty for an unbounded drive.
      # The call-site target is validated here rather than at the stop, so a
      # typo'd name raises before any stage runs.
      def stopping_bounds
        [named_bound(@to, @through), @journey.journey_bound].compact
      end

      # :reek:ControlParameter :reek:NilCheck — the two spellings are the point.
      def named_bound(to, through)
        raise ArgumentError, "traverse accepts to: or through:, not both" if to && through

        name = (to || through)&.to_sym
        return unless name

        raise StageError, "unknown stage #{name.inspect} for #{@journey.class}" unless
          @journey.journey_known_stage?(name)

        to ? Bound.to(name) : Bound.through(name)
      end

      # Drives the conveyance's step enumerator — the same condoned
      # bespoke-driving path callers use by hand, so any enumerator-capable
      # conveyance honors bounds — until any bound holds. Iterated with `each`,
      # not `next`: `next` would run the conveyance on an Enumerator's internal
      # Fiber, and a bespoke driver's or host listener's own `throw` must still
      # reach the caller's `catch`. An exhausted conveyance (snag or finish) ends
      # `each` exactly as it ends a full walk.
      #
      # Nearest wins by observation, never by arithmetic: there is deliberately
      # no itinerary-index comparison to decide which bound is nearer, so
      # diversions (off-itinerary, no index at all) and re-entered stages (the
      # log tolerates repeats, ADR-0002) need no special case — whichever bound
      # holds first at a given step is the one that stops the drive.
      #
      # `stops?` is asked twice per bound on purpose: once before the drive
      # starts (a bound already satisfied needs no step at all) and once per
      # yield inside `each`, at the point a step could have moved it.
      # :reek:DuplicateMethodCall — see above.
      def steer(bounds)
        journey = @journey
        return if bounds.any? {|bound| bound.stops?(journey, nil) }

        picked_conveyance.call(journey).each do |attempted|
          break if bounds.any? {|bound| bound.stops?(journey, attempted) }
        end
      end
    end
  end
end
