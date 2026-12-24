# frozen_string_literal: true

module Journeys
  module Journey
    # The default block each of a class's needs runs: its own, or for a need
    # declared `default_of:` (or `same_as:`) the named need's declared block,
    # followed down a chain to its last link, the sharer's source (ADR-0040).
    # Only the block is shared. The sharer keeps its own `fresh:`,
    # `as:` and `@` form, is answered under its own address, and never asks
    # the need it names.
    #
    # It holds no state of its own: every read walks the chain against the
    # owner's needs as they stand, so a need declared later, by an `include`
    # below the sharer or redeclared in a subclass, is the one read. Every
    # refusal is a `StageError`: it surfaces at an ask or a drive, far from
    # where the block was written, and an `ArgumentError` there would snag
    # and be retried as a business fault.
    class NeedDefaults
      ARROW = " → "
      REFUSALS = {
        undeclared: "default_of:/same_as: %<target>s names no need %<label>s declares; " \
                    "declare need(%<target>s) { … }, or include the module that does",
        blockless: "default_of:/same_as: %<target>s has no default block to share; " \
                   "give %<target>s a block, or give %<sharer>s its own",
        cycle: "default_of:/same_as: forms a cycle: %<cycle>s"
      }.freeze

      def initialize(needs:, owner:)
        @needs = needs
        @owner = owner
      end

      # The block `key` runs, or nil for a name the class never declared.
      def block_for(key)
        declaration = @needs[key] or return
        declaration.shares ? shared_block(declaration, chain_from(key)) : declaration.block
      end

      # The need whose block `key` runs through `default_of:`, the last link
      # of its chain. Nil for a need that shares nothing, or for a chain
      # ending at a need the class does not declare, or in a cycle. Whether
      # the root has a block of its own is the caller's to ask.
      def source_of(key)
        chain = chain_from(key)
        root = chain.last
        root if chain.size > 1 && !closes_cycle?(chain) && @needs.key?(root)
      end

      # The source `key` shares, only when it has a block of its own: the
      # block a sharer runs. A source answered by `name!` or a provision has
      # none.
      def block_source_of(key)
        source = source_of(key)
        source if source && @needs.fetch(source).block
      end

      private

      # `key` and every name its `default_of:` leads to, in order. The walk
      # stops at a need that shares nothing, a name the class does not
      # declare, or the first name it reaches twice.
      def chain_from(key)
        chain = [key]
        while (link = @needs[chain.last]&.shares)
          chain << link
          break if closes_cycle?(chain)
        end
        chain
      end

      # Whether the walk's last name is one it had already walked.
      def closes_cycle?(chain) = chain[0...-1].include?(chain.last)

      # The block at the root of `sharer`'s chain.
      def shared_block(sharer, chain)
        root = chain.last
        return refuse_cycle!(sharer.name, chain.drop(chain.index(root))) if closes_cycle?(chain)

        naming_link = @needs.fetch(chain[-2])
        target = @needs.fetch(root) { refuse!(naming_link, :undeclared) }
        target.block or refuse!(naming_link, :blockless)
      end

      # Blamed on the need the cycle returns to: breaking it there fixes
      # every sharer that reaches it.
      def refuse_cycle!(sharer, cycle)
        returned_to = cycle.last
        reached = sharer == returned_to ? "" : ", reached from #{sharer.inspect}"
        refuse!(@needs.fetch(returned_to), :cycle, cycle: "#{cycle.map(&:inspect).join(ARROW)}#{reached}")
      end

      def refuse!(link, reason, **facts)
        label = Journey.class_label(@owner)
        sharer = link.name.inspect
        facts = { label:, sharer:, target: link.shares.inspect, **facts }
        raise StageError, "need #{sharer} on #{label}: #{REFUSALS.fetch(reason) % facts}"
      end
    end
  end
end
