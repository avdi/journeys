# frozen_string_literal: true

module Journeys
  module Journey
    # What a journey is kitted out with (ADR-0013): the conveyance that drives
    # its stages, the provisioner that satisfies its needs, the companions it
    # travels with, the enactor its effects cross, the strategy that launches
    # it, how it reads a child's trouble, the listeners watching, the concierge
    # that keeps time, the courier that carries mail, and the minter that
    # names each fresh ask.
    #
    # **Derived, never manufactured.** `with` stamps `derived_from: self`, which
    # is what gives the outfit tree its edges — an outfit knows what it came
    # from, so the outfit structure mirrors the journey structure. Building one
    # from nothing inside a running program silently discards every decision the
    # application made and answers "nothing" to each of them, which reads as a
    # deliberate answer; derivation makes a narrow change narrow.
    #
    # **Choices are fixed, scopes are shared.** The choices — conveyance,
    # provisioner, companions, enactor, launch strategy, condition strategy —
    # fix at derivation, because nobody swaps a provisioner out from under a
    # running journey and a parent that wants different kit derives one. The
    # scopes — the listener list, the concierge, the courier and the minter — are
    # collaborators a derived outfit shares *by reference* unless a derivation
    # replaces them, so appending a listener to a top-level outfit reaches
    # every descendant on its next event.
    #
    # **A nil slot is unset, deliberately**, wherever a rung below can answer:
    # conveyance falls to the journey class's declared default, launch strategy
    # to `Journey.default_launch_strategy`, and `on_error` to the class's declared
    # reading. Provisioner, companions and enactor have no rung below them, so
    # the null kit carries the null objects themselves. The seed a host
    # configures at boot keeps `NullCompanions`: companions are answered only
    # by a test harness.
    #
    # The **courier** (ADR-0019) is a scope for the same reason: mail between a
    # parent and its detached children only works if their outfits reach the same
    # one, and undelivered mail is live state. Replacing it at a derivation is
    # therefore meaningful rather than routine — it draws a **postal boundary**,
    # a subtree whose mail cannot reach outside and cannot be reached. The null
    # kit carries a real one, not a null object: a null courier would make `post`
    # a silent drop, and a silent drop is the one behavior no courier is allowed.
    #
    # The **minter** (ADR-0038) names each fresh ask, and is a scope like the
    # concierge: replacing it at a derivation gives a subtree its own count of
    # fresh asks. The null kit carries a real minter, not a null object: a null
    # minter would hand every fresh ask the same instance, and freshness is the
    # one thing a minter may not drop.
    #
    # There is deliberately **no guide slot** (ADR-0015): a guide governs the one
    # excursion that named it and never descends. The **concierge** (ADR-0020) is a
    # scope like the listener list — a timer wheel and a select set are live
    # state spanning the tree, and one clock per tree is the whole virtual-clock
    # story — so replacing it at a derivation gives a subtree its own sense of
    # time, which is how a spec scopes a virtual clock without touching the
    # process.
    #
    # The **posture** (ADR-0011) is the odd one out: it is not a seam but the
    # name of the diagnostic bundle a derivation attached, kept so anyone
    # holding the outfit can ask what it is checking. `with(diagnostics: :strict)`
    # sets it and grows a *new* listener list, because the parent's list is
    # shared by reference with every other descendant and a posture worn here
    # must not reach them.
    Outfit = Data.define(:conveyance, :provisioner, :companions, :enactor,
                         :launch_strategy, :on_error, :listeners, :concierge,
                         :courier, :minter, :posture, :derived_from) do
      # The null kit: what a bare `Journey.new.traverse` in a spec or a script is
      # outfitted with, and byte-for-byte what it behaved as before outfits
      # existed.
      def self.null
        new(conveyance: nil, provisioner: NullProvisioner.new, companions: NullCompanions.new,
            enactor: NullEnactor.new, launch_strategy: nil, on_error: nil, listeners: [],
            concierge: Concierge.new, courier: Courier.new, minter: UuidMinter.new, posture: nil,
            derived_from: nil)
      end

      # `diagnostics:` is a posture name rather than a slot, so it is peeled out
      # of the changes and spent on the two members it actually sets. Wearing
      # the posture this outfit already wears attaches nothing, since a second
      # set of listeners would report every finding twice.
      def with(**changes)
        wanted = changes.delete(:diagnostics)
        return super(**changes, derived_from: self) unless wanted && wanted != posture

        attached = changes.fetch(:listeners, listeners) +
          Diagnostics.listeners_for(wanted)
        super(**changes, listeners: attached, posture: wanted, derived_from: self)
      end
    end
  end
end
