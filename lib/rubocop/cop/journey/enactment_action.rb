# frozen_string_literal: true

require_relative "held/ratchet"
require_relative "enactment_action/settings"
require_relative "enactment_action/action_body"

module RuboCop
  module Cop
    module Journey
      # Reports an enactment's action doing more than one handover
      # (ADR-0041). An action hands something to the world and nothing comes
      # back into the journey: it writes no journey state, emits nothing,
      # never loops, has no `rescue`, never ends its own run, and is one
      # statement. A result the journey reads is a need, or a transact if
      # repeating the effect would be harmful.
      #
      # An action's body is the body of a def given to a receiverless
      # `enact` or `transact` (`enact def x!`, `stage enact def x!`,
      # `transact def x!`, options after the def included), or of a block
      # given to one (the declaration `enact(:x) { }` and the call a stage
      # makes, `enact(:x, item) { }`).
      #
      # Each hit has a category, which names its line in `Held`:
      #
      #   | Category      | Hit                                                 |
      #   |---------------|-----------------------------------------------------|
      #   | `StateWrites` | an ivar or class variable assigned (`@x =`,         |
      #   |               | `@x +=`, `@h[k] ||=`) or its collection mutated     |
      #   |               | (`@x <<`), an assignment through an ivar or `self`  |
      #   |               | (`@x.y =`, `self[:x] =`), or the run's own row      |
      #   |               | written (`update!`, `save`)                         |
      #   | `Emits`       | `emit` or `safe_emit`, receiverless or `self.`      |
      #   | `Loops`       | a block given to an iterator, `loop`, `while`,      |
      #   |               | `until` and `for`                                   |
      #   | `Rescues`     | each `rescue` clause, modifier included             |
      #   | `RunEndings`  | `fail!` or `abandon!`, receiverless or `self.`      |
      #   | `Statements`  | more than `MaxStatements` statements, counted in    |
      #   |               | the body a `begin`, `rescue` or `ensure` wraps;     |
      #   |               | reported on the first one past the limit            |
      #
      # A loop over the action's own argument is a loop over effects: each
      # pass is a write, and the ledger records the batch as one handover, so
      # a failure partway leaves writes no entry records, and a replay
      # repeats them. A block cannot say whether it projects or acts, so an
      # iterator in argument position is a hit too: argument shaping belongs
      # in the docket's `payload:`, and the action hands over what it is
      # given. Abandoning another run (`run.abandon!`) is an ordinary
      # handover.
      #
      # Limits: the cop reads one file and the body only. A helper the body
      # calls hides from it, and so does an action declared bare (`enact :x`,
      # `via:`) and written as a separate `def x!`; the `effect_wrote_state`
      # diagnostic sees what an action wrote at run time. A method reference
      # handed to an iterator (`each(&:save!)`) runs no block in the body and
      # is not a loop here. Statements nested in one `if` or `transaction do`
      # count as one. A run-ending helper (`fail_stepped_after_purge`), an
      # emit through another receiver, a logger, an `ensure` clause, a
      # `raise` and `instance_variable_set` are not read. Of a collection's
      # mutators, only those a collaborator rarely answers count (`<<`,
      # `push`, `concat`, `merge!` and the like). `@seen.delete(k)` and
      # `@cache.clear` write state but go unreported, because
      # `@repository.delete(item)` is a handover. The `effect_wrote_state`
      # diagnostic sees such a write at run time when `@seen` is a snapshot
      # member or a field; a plain ivar mutated in place is seen by neither.
      #
      # `Held` is the ratchet `Held::Ratchet` describes, per category and
      # file. A held file that is gone, or that `Include` and `Exclude` keep
      # out, is never investigated, so
      # spec/rubocop/cop/journey/enactment_action_held_allowances_spec.rb
      # checks those, and that each held line names the issue that removes it.
      #
      # @example
      #   # bad
      #   enact def relaunch_chunk!(chunk:)
      #     @runs << launcher.launch(chunk)
      #   end
      #
      #   # good
      #   docket unique_by: ->(chunk:) { chunk.map(&:id).sort.join(",") }, to: Integer
      #   transact def relaunch_chunk!(chunk:) = launcher.launch(chunk).id
      #
      #   # bad
      #   enact def record_item_sources!(item:)
      #     item.sources.each { ShowNoteSource.cite(item, _1) }
      #   end
      #
      #   # good
      #   stage def record_sources = item.sources.each { record_source(item:, source: _1) }
      #   docket unique_by: ->(item:, source:) { [item.id, source.id].join(":") }
      #   enact def record_source!(item:, source:) = ShowNoteSource.cite(item, source)
      class EnactmentAction < Base
        include Held::Ratchet

        # The configurations whose error has been reported, so a run reports
        # it once.
        REPORTED_CONFIG_ERRORS = ObjectSpace::WeakMap.new

        def_node_matcher :action_def, "(send nil? {:enact :transact} $def ...)"
        def_node_matcher :action_block, "(any_block (send nil? {:enact :transact} ...) _ $_)"

        # An unreadable configuration leaves `@hits` unset, so the rest of
        # the file's investigation does nothing.
        def on_new_investigation
          @hits = nil
          settings
          @hits = {}
        rescue Held::Unreadable => error
          report_config_error(error.message)
        end

        def on_send(node) = action_def(node) { collect(_1.body) }

        def on_block(node) = action_block(node) { collect(_1) }
        alias on_numblock on_block
        alias on_itblock on_block

        def on_investigation_end
          return unless @hits

          report_held(@hits.values, settings.allowances)
        end

        private

        def settings = @settings ||= Settings.new(cop_config)

        # Keyed by category and place, so a hit inside an action nested in
        # another is counted once.
        def collect(body)
          return unless @hits && body

          ActionBody.new(body, max_statements: settings.max_statements).hits.each do |hit|
            @hits[[hit.category, hit.range]] ||= hit
          end
        end
      end
    end
  end
end
