# frozen_string_literal: true

module Journeys
  module Journey
    # The opaque token that names a journey for delivery (ADR-0019).
    #
    # A handle, not an *address*: an address describes a location, and delivery
    # schemes differ per outfit — an inline courier keys a Hash, a ractor courier
    # names a port — so the token deliberately describes nothing. A handle only
    # promises you can grip it. (`address:` is also already the visitor walk's
    # word for the Symbol path from the outfit's root, ADR-0018, and one word
    # carrying two identities is a bug in the glossary.)
    #
    # **It grants exactly one right: to post.** It never grants reading another
    # journey's mail — the inversion that makes an Erlang pid safe to hand
    # around, and it holds here for the same reason.
    #
    # Frozen and shareable, because a handle rides *inside* mail: a request/reply
    # protocol spells its reply address as a member, and the freight rule (ADR-0019)
    # would otherwise refuse the message carrying it.
    #
    # Flight-only, like a `Trouble` (ADR-0019): never a snapshot member, no codec. A
    # handle means something only to the courier that minted it, and a resumed
    # run has a fresh courier in a fresh process — so a journey that must
    # re-establish contact re-derives handles from the children it re-excurses,
    # exactly as it re-derives every other live collaborator.
    class Handle
      attr_reader :name

      def initialize(name)
        @name = name
        freeze
      end

      def to_s = "#<Journey::Handle #{@name}>"
      alias inspect to_s
    end
  end
end
