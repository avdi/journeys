# frozen_string_literal: true

module Journeys
  module Journey
    # The roll-call after a party rejoins (ADR-0017): who arrived, and who came
    # back hurt. `troubled` is made of `Trouble`s, so one vocabulary and one
    # handler shape cover a single excursion and a whole detachment alike.
    #
    # A muster appears only when there was trouble to describe — a clean rejoin
    # returns what it always returned, the children themselves. Always returning
    # one would tax the common path with `in Muster(troubled: [], arrived:)` at
    # every call site to regularize the rare one.
    #
    # Flight-only, like the Troubles it holds: it carries journeys rather than
    # descriptions of them, defines no codec, and never becomes a snapshot
    # member (ADR-0008).
    Muster = Data.define(:arrived, :troubled) do
      def clean? = troubled.empty?

      # What a propagating owner is owed: a failure first, since it is the one
      # that ends the run, and otherwise the first snag, which parks it.
      def propagation = troubled.find(&:failed?) || troubled.first
    end
  end
end
