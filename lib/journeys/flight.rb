# frozen_string_literal: true

require "journeys/errors"

module Journeys
  module Journey
    # The root of the drive in progress: the first journey whose stage is
    # running on this fiber, and so the run every event below it was caused by.
    #
    # A property of the drive and not of any journey, so nothing here is stored
    # on a child or survives a snapshot — a restored child is driven again from
    # inside its parent's stage, and finds the same root there. Fiber-local for
    # the reason the ambient outfit is: a request, a job and a guest fiber each
    # see only their own drive, and a guest minted inside a stage inherits its
    # parent's.
    #
    # Fiber storage holds a `FlightCell` naming the root, not the root itself.
    # Storage is copied shallowly into a fiber or thread created inside a stage,
    # so every copy shares the one cell, and the outermost drive clears it on
    # exit: a straggler that outlives the stage finds no root and pins no run.
    #
    # The journey is held, not its identity, so an event emitted after the root
    # is first saved names the row it now has.
    ROOT_IN_FLIGHT = :journey_root_in_flight
    ROOT_KEYS = %i[root_journey root_journey_id].freeze
    private_constant :ROOT_IN_FLIGHT, :ROOT_KEYS

    # What fiber storage holds for the drive: the root while it runs, nothing
    # once the outermost drive has exited.
    class FlightCell
      attr_reader :journey

      def initialize(journey) = @journey = journey

      def clear = @journey = nil
    end
    private_constant :FlightCell

    def self.root_in_flight = Fiber[ROOT_IN_FLIGHT]&.journey

    # Names `journey` the root unless a drive is already under way, in which
    # case it only yields. The outermost drive clears the cell it made on every
    # exit, including a throw and a raise.
    def self.in_flight(journey)
      return yield if root_in_flight

      cell = Fiber[ROOT_IN_FLIGHT] = FlightCell.new(journey)
      yield
    ensure
      if cell
        cell.clear
        Fiber[ROOT_IN_FLIGHT] = nil
      end
    end

    # A join key under the names an event carries a root by, for an emitter
    # that knows which run it is about but runs outside any stage: there the
    # run is its own root.
    def self.as_root(identity) = identity.to_h {|key, value| [:"root_#{key}", value] }

    # The root's join key. Read on a path that must not raise, exactly as
    # `identity_of` is: a host's broken `journey_identity` costs the id, never
    # the event.
    def self.root_identity = as_root(identity_of(root_in_flight))

    # A caller naming a root, or half of one, names it as it gave it, as a caller
    # naming a run does: our `root_journey:` beside its `root_journey_id:` would
    # name a run that does not exist.
    def self.root_for(attrs) = attrs.keys.intersect?(ROOT_KEYS) ? {} : root_identity
  end
end
