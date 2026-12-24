# frozen_string_literal: true

require_relative "held/ratchet"
require_relative "implicit_world"
require_relative "undeclared_world_read/settings"
require_relative "undeclared_world_read/receivers"
require_relative "undeclared_world_read/exempt_locations"
require_relative "undeclared_world_read/hit"

module RuboCop
  module Cop
    module Journey
      # Reports a journey reading the world through a collaborator it never
      # declared as a need. A journey reads the world only through its needs
      # and constructor inputs (ADR-0005, ADR-0037), so that a spec can state
      # every input and a resumed run asks again for what it needs. A
      # companion is a collaborator, not a free pass: a call on one that
      # returns outside data the journey then branches on, made from a plain
      # method body, is an undeclared seam. `Journey/ImplicitWorld` reports
      # the clock, randomness, the environment and the other telltales; this
      # cop reports the reads those never see.
      #
      # A read is a call to a read verb on a receiver that is the world:
      #
      #   | Category   | Receiver                                            |
      #   |------------|-----------------------------------------------------|
      #   | Companions | a companion declared in the class, or a bare name   |
      #   |            | ending `_repository`, `_store`, `_adapter` or       |
      #   |            | `_policy`, or `*_maker.call(...)`                   |
      #   | Records    | a CamelCase constant (an ActiveRecord class), alone |
      #   |            | or narrowed by `where`, `order`, `joins` and kin    |
      #
      # The read verbs are `Settings::RELATION_VERBS` (`where`, `find`,
      # `find_by`, `exists?`, `pluck`, `count`, `sum`, `maximum`, `first`,
      # `to_a` and kin) and `Settings::PORT_VERBS` (a repository's, store's
      # and policy's own query verbs). `ReadVerbs` adds to them, and
      # `NotRecords` adds to the constants that are not records (`Array`,
      # `Struct`, `Time` and kin). Only the outermost read of a chain is
      # reported, and a read on an in-memory collection, a row the journey
      # holds, or a constant written in capitals is not a read of the world.
      # A journey class is decided as `Journey/ImplicitWorld` decides it, from
      # that cop's `JourneyModules` and `JourneySuperclasses`, and only the
      # bodies of its methods are read.
      #
      # Four locations exempt a read:
      #
      #   | Location                                   | Why                  |
      #   |--------------------------------------------|----------------------|
      #   | the body of a `need`/`need_fresh` block    | it is the need       |
      #   | the body of a `companion` block            | it is the companion  |
      #   | an `enact`/`transact` body, an `excurse`   | one handover owns it |
      #   | block                                      |                      |
      #   | a result handed straight to an `enact`,    | the handover carries |
      #   | `excurse` or an enactment the class        | it                   |
      #   | declares                                   |                      |
      #
      # A result is handed straight when the read, or a chain it starts, is an
      # argument of the call, or the value of a keyword argument. A result
      # held in a local variable or an instance variable first is not.
      #
      # `Held` is the same exact-match ratchet `Journey/ImplicitWorld` keeps,
      # per category and file: more hits than held reports every hit, fewer
      # reports the stale allowance. A held file that is gone, or that
      # `Include` and `Exclude` keep out, is checked by
      # spec/rubocop/cop/journey/implicit_world_held_allowances_spec.rb.
      #
      # @example
      #   # bad
      #   stage def sweep = remove(note_repository.pertinent_until_before(cutoff).to_a)
      #
      #   # good
      #   need(:expired_items) { note_repository.pertinent_until_before(cutoff) }
      #   stage def sweep = remove(expired_items)
      #
      #   # good
      #   stage def sweep = excurse(Remover, items: note_repository.find(*ids))
      class UndeclaredWorldRead < Base
        include Held::Ratchet

        REPORTED_CONFIG_ERRORS = ObjectSpace::WeakMap.new

        def on_new_investigation
          @settings = Settings.new(cop_config, journey_config: config.for_cop("Journey/ImplicitWorld"))
          @journey_classes = ImplicitWorld::JourneyClasses.new(@settings)
          @receivers = Receivers.new(@settings)
          @hits = []
        rescue Held::Unreadable => error
          report_config_error(error.message)
        end

        def on_send(node)
          return unless @hits

          hit = hit_at(node) or return
          @hits << hit
        end
        alias on_csend on_send

        def on_investigation_end
          return unless @hits

          report_held(@hits, @settings.allowances)
        end

        private

        def hit_at(node)
          owner = @journey_classes.journey_of(node) or return
          kind = @receivers.read_kind(node, owner) or return
          return if @receivers.read_by_outer_call?(node, owner)

          Hit.new(kind:, node:) unless ExemptLocations.new(node, owner, @receivers).exempt?
        end
      end
    end
  end
end
