# frozen_string_literal: true

module Journeys
  module Journey
    # The children a journey has in flight right now (ADR-0018): pushed when a child
    # is driven or detached, pruned the moment it is over.
    #
    # It exists because a parent's relationship to its children is a **tree**,
    # and before this the tree was only real for children that happened to be
    # declared snapshot members. A bare `excurse(child)` held its child in a
    # local variable; the child snagged, the stage unwound, and the object was
    # garbage. Two visitors over the same tree would then disagree — an
    # inventory visitor and a snapshot visitor seeing different children — with
    # the difference being a persistence detail leaking into a structural
    # question.
    #
    # **Deliberately not a snapshot member.** This records what *exists*; a save
    # carries what a class *declared*. That asymmetry is the design rather than
    # a gap (ADR-0018), and it is worth saying out loud because a register the tree
    # walk reads and the save ignores otherwise reads as a bug later.
    #
    # **Pruning is not optional.** The register holds strong references, so a
    # parent that excurses in a loop would accumulate children for its own
    # lifetime. A child is pruned when it is *over* — arrived or failed — which
    # is why the `ensure` that prunes cannot be narrowed to the success path: a
    # terminal child pinning memory for the parent's life is the same leak.
    class Children
      include Enumerable

      # A child and the address it was excursed under, where there is one — the
      # name a resumed child is found by, and the same name a provisioner would
      # answer for it (ADR-0012). A detachment carries none: its members are
      # addressed through the collection that names them.
      Held = Data.define(:child, :address) do
        # :reek:NilCheck — a detachment holds no address, and nothing is looked
        # up under one, so the two nils must not find each other.
        def parked_at?(name) = !name.nil? && address == name && child.journey_waiting?
      end
      private_constant :Held

      def initialize = @held = []

      def each(&) = @held.each {|held| yield(held.child) }

      def empty? = @held.empty?

      def length = @held.length

      # A child stays on the register while it is still somewhere — a snagged
      # child is parked and resumable, so it is very much in flight.
      #
      # Idempotent for the one pair that can legitimately recur: the same
      # object, redriven under the address it is already held at (a slot
      # excursion rejoining its own snagged child, ADR-0012). Anything else —
      # a different object, even at the same address — welcomes as a second
      # entry, same as always.
      def welcome(child, as: nil)
        return child if @held.any? {|held| held.address == as && held.child.equal?(child) }

        @held << Held.new(child:, address: as)
        child
      end

      def release(child)
        return unless child.journey_over?

        @held.reject! {|held| held.child.equal?(child) }
      end

      # A journey that ends discharges whatever it was still holding: nothing
      # below it can be in flight once it is over itself.
      def dismiss = @held.clear

      # The one child an excursion may resume rather than rebuild (ADR-0020).
      #
      # An owner whose child parks on a wake parks with it, and its stage
      # re-runs from the top when the wake comes due — so without this the
      # excursion would build a *new* child, discarding whatever the parked one
      # had accumulated. A retrying guide's attempt count is the case that made
      # it visible: rebuilt, the ladder restarts and the attempts never run out.
      #
      # Only a child **on wait** is resumed here. A bare or named `excurse`
      # rebuilds a snagged child, because for those forms the rebuild *is* the
      # retry and taking that from the owner would change what `excurse`
      # promises. A *declared, argument-free* excursion's snag is rejoined
      # too, but through `held_as` below, since this address-only lookup
      # cannot tell a slot call from any other.
      #
      # And only where the address names one child: repeats deliberately share
      # an address and so name nobody (ADR-0018), and an ambiguous resume would hand
      # back the wrong sibling. Those re-run, which is what "never promised a
      # stable name" entitles them to.
      def parked_at(address) = sole_held_child {|held| held.parked_at?(address) }

      # The child held under `address`, whatever it is doing right now — for
      # `journey_drive_excursion`'s own rejoin check (ADR-0012), which cares
      # whether a slot's child merely isn't over, not whether it happens to be
      # waiting.
      def held_as(address) = sole_held_child {|held| held.address == address }

      private

      # The one entry answering `condition`, where "one" is load-bearing: a
      # shared address naming more than one candidate means the caller cannot
      # tell them apart either, and `nil` is the honest answer `parked_at` and
      # `held_as` both already promise for that case.
      # :reek:FeatureEnvy — picking the sole match is arithmetic over the
      # candidates, and there is nothing else to ask.
      def sole_held_child(&)
        matching = @held.select(&)
        matching.first.child if matching.one?
      end
    end
  end
end
