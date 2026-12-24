# frozen_string_literal: true

module Journeys
  module Journey
    # One child's trouble, as the owner's `case … in` sees it (ADR-0014): the child
    # itself — not a description of it, because every idiom the design promises
    # takes the journey (inspect the parked child, rejoin it on retry, abandon a
    # sibling) — the reason it stopped, and which kind of stop it was.
    #
    # Snagged and failed stay distinguishable because a parent downgrading a
    # failure into data must be able to know that is what it is doing; the value
    # carries the distinction and the owner judges it.
    #
    # Flight-only: no codec, never a snapshot member. Trouble that must cross a
    # stage boundary is extracted as identifiers (ADR-0008).
    Trouble = Data.define(:child, :reason, :failed) do
      def failed? = failed

      def snagged? = !failed

      # What a propagating owner is owed. One child's trouble is its own; the
      # method exists so a strategy reads a `Trouble` and a `Muster` the same way.
      def propagation = self

      def deconstruct_keys(_keys) = { child:, reason:, failed:, snagged: snagged? }
    end
  end
end
