# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # The harness's own verdict about a story — never a journey's:
      # `Retrace` is a `StandardError`, not a `StageError`, so nothing inside
      # a journey should ever see it.
      class RetraceFailed < StandardError
        attr_reader :stage, :outcome, :journal

        def initialize(message, stage:, outcome:, journal:)
          @stage = stage
          @outcome = outcome
          @journal = journal
          super(message)
        end
      end

      # Replays a travelog to a stage, a checkpoint, or its end on the bench
      # and hands back the journey standing there.
      #
      # `travelog:` names which travelog is in play — `:default` when absent.
      # `target:` resolves, in this order:
      #
      # - nil → the travelog in play, walked to its end.
      # - a declared travelog's name → that travelog, walked to its end. If
      #   `travelog:` was also given and disagrees, that is a caller mistake
      #   and raises rather than letting either side silently win.
      # - a stage of the class → the travelog in play, walked to that stage.
      #   `:finished` takes this path so `Scout#target_stage=` refuses it in
      #   its own words.
      # - anything else → a checkpoint the travelog in play lays down, found
      #   by walking it: the walk either records it and stops there, or ends
      #   without it and the contract fails listing the class's stages, in
      #   case the name was a typo'd stage. On the final link it also names
      #   how to reach a checkpoint another travelog lays down (ADR-0030).
      #
      # A branch replays its parent first, to the stage or checkpoint it
      # branches from, and each link's contract is checked before the next
      # link runs, so a child body only ever runs from where its parent was
      # meant to stand. A stage counts as reached only when the journey
      # stands on it unsnagged.
      #
      # `subject:` supplies the root journey for a bodied travelog:
      # `Retrace`'s own algorithm arms the root with it when starting a
      # bodied travelog — the body's own `start`, or its first verb that
      # needs a journey, is what actually starts it — and has nowhere else
      # to get a subject from.
      #
      # :reek:TooManyMethods — one method per check `check_contract!`
      # dispatches to, plus one per case of resolving what target/travelog:
      # mean together.
      # :reek:DataClump — `target`/`travelog` are `TestBench#retrace`'s own two
      # keywords for "what to walk to"; `initialize`, `run_link` and
      # `check_contract!` each need both for a different reason (accepting
      # the call, driving one link, checking one link's outcome), not because
      # they share a concept two of them could shed by wrapping it up.
      class Retrace
        # One travelog's turn in the chain: where it was to stop, whether it
        # arrived there and left its body early, and the branch it was walked
        # for (nil on the final link).
        Link = Data.define(:travelog, :target, :reached, :child) do
          def checkpoint = target[:checkpoint]
        end

        NOT_THROWN = Object.new.freeze
        private_constant :Link, :NOT_THROWN

        def initialize(scout:, travelogs:, target:, subject:, travelog: nil)
          @scout = scout
          @travelogs = travelogs
          @target = target&.to_sym
          @subject = subject
          @requested_travelog = travelog&.to_sym
        end

        def call
          travelog, target = resolve
          @scout.ends_at = travelog.ends_at
          walk_chain(@travelogs.lineage_of(travelog), target)
          # A body that never speaks a journey-needing verb leaves a bodied
          # root armed but unstarted; the scout handed back always has one.
          @scout.ensure_started!
          @scout
        end

        # The root selected by the same target rules `call` will use.
        def root_travelog = @travelogs.lineage_of(resolve.first).first

        private

        # ── Resolving what "target" means ───────────────────────────────

        def resolve = @resolve ||= resolve_target

        # :reek:NilCheck — an absent target means "to the end", a legitimate
        # answer alongside a travelog name, a stage, and a checkpoint.
        def resolve_target
          return resolve_to_end if @target.nil?
          return resolve_named_travelog if @travelogs.declared?(@target)
          return resolve_stage if resolves_as_stage?(@target)

          resolve_as_checkpoint
        end

        def resolve_named_travelog
          assert_no_travelog_conflict!(@target)
          to_the_end(@travelogs.fetch(@target))
        end

        def resolve_as_checkpoint = [effective_travelog, no_target.merge(checkpoint: @target)]

        def resolve_to_end = to_the_end(effective_travelog)

        def resolve_stage = [effective_travelog, no_target.merge(stage: @target)]

        # `fetch` honors `:default` on its own; the `||` here only supplies
        # it when nothing was requested.
        def effective_travelog = @travelogs.fetch(@requested_travelog || :default)

        # `:finished` takes the stage path only so `Scout#target_stage=` refuses
        # it with its own wording.
        def resolves_as_stage?(name) = name == :finished || @scout.stage?(name)

        # A target that names its own travelog may not conflict with `travelog:`.
        def assert_no_travelog_conflict!(resolved_name)
          return unless @requested_travelog && @requested_travelog != resolved_name

          raise ArgumentError,
                "retrace named travelog #{@requested_travelog.inspect}, but target " \
                "#{@target.inspect} belongs to #{resolved_name.inspect}"
        end

        def to_the_end(travelog) = [travelog, end_of(travelog)]

        # A bodied travelog's "end" is its own `ends_at` contract — its
        # failure wording ("was to end at :x; y instead") is distinct from a
        # bare stage-name target's, so it rides its own `ends_at:` slot
        # rather than `stage:`.
        # A snapshot-form travelog has no body to drive further, so its
        # whole story ends exactly where it parks — that IS a stage target.
        # :reek:FeatureEnvy — reading a travelog's own shape to build its
        # end-of-story target is the job.
        def end_of(travelog)
          return no_target.merge(stage: travelog.at) if travelog.snapshot

          no_target.merge(ends_at: travelog.ends_at)
        end

        def no_target = { checkpoint: nil, stage: nil, ends_at: nil }

        # ── Running the chain ────────────────────────────────────────────

        # One link per travelog in the chain, oldest first: a parent stops at
        # its child's `at:` — the stage or checkpoint it branches from — and
        # the last link stops at the overall target. Each link's contract is
        # checked before the next link runs.
        def walk_chain(chain, final_target)
          start_root!(chain.first)
          chain.zip(chain.drop(1) + [nil]).each do |travelog, child|
            target = child ? branch_target(child) : final_target
            reached = run_link(travelog, target)
            check_contract!(Link.new(travelog:, target:, reached:, child:))
          end
        end

        # A branch starts where its parent stands at the branch point.
        # Checkpoint names never repeat a stage name (`Scout#checkpoint`
        # refuses one), so the name alone says which kind of point it is.
        def branch_target(child)
          point = child.at
          @scout.stage?(point) ? no_target.merge(stage: point) : no_target.merge(checkpoint: point)
        end

        # A snapshot root has no body: its link only applies the target its
        # parked journey is checked against.
        def run_link(travelog, target)
          apply_target(target)
          outcome = catch(:retrace_arrived) {
            @scout.running_travelog_body { travelog.body&.call(@scout) }
            NOT_THROWN
          }
          outcome != NOT_THROWN
        ensure
          clear_target!
        end

        def apply_target(target)
          @scout.checkpoint_target = target[:checkpoint]
          @scout.target_stage = target[:stage]
        end

        def clear_target!
          @scout.checkpoint_target = nil
          @scout.target_stage = nil
        end

        # :reek:FeatureEnvy — a root's own shape (snapshot or bodied) decides
        # how it starts.
        def start_root!(root)
          snapshot = root.snapshot
          return @scout.start(snapshot.park(root.journey_class, root.at)) if snapshot

          @scout.start_lazily(@subject)
        end

        # ── The contract ─────────────────────────────────────────────────

        # A link reaches a checkpoint whenever its body records it, whatever
        # else happened on the link. Every link of the chain checks this, a
        # parent's own included, so a story that never reaches the point its
        # child branches from fails here rather than letting the child's body
        # run from wherever it stood.
        # A link that has not started its journey yet (a body that only
        # reached a checkpoint, or spoke no journey-needing verb) is started
        # before any contract that asks about one.
        # :reek:FeatureEnvy — the link's own target shape is what decides
        # which contract applies.
        def check_contract!(link)
          travelog = link.travelog
          target = link.target
          checkpoint = link.checkpoint
          return if checkpoint && link.reached

          @scout.ensure_started!
          fail_reaching(travelog, unreached_checkpoint_detail(link)) if checkpoint

          stage = target[:stage]
          return check_stage!(travelog, stage) if stage

          check_finish!(travelog, target[:ends_at])
        end

        def unreached_checkpoint_detail(link)
          checkpoint_name = link.checkpoint.inspect
          "never reached #{checkpoint_name}; #{@scout.standing}. #{unfired_checkpoint_hint(link)}"
        end

        # Only a name no stage answers to reaches the checkpoint path, so an
        # unfired one may be a typo'd stage: the message lists the class's
        # stages, and on the final link names how to reach a checkpoint another
        # travelog lays down, and where a travelog of that name out of sight
        # is declared.
        # :reek:FeatureEnvy — naming the link's own travelog and branch is the job.
        def unfired_checkpoint_hint(link)
          checkpoint = link.checkpoint
          name = checkpoint.inspect
          head = "#{name} is not a stage of #{@scout.journey_class_name} " \
                 "(it declares #{@scout.stage_names.inspect}) and travelog #{link.travelog.name.inspect} " \
                 "did not checkpoint it on this walk"
          child = link.child
          if child
            "#{head}, so travelog #{child.name.inspect} cannot branch from it"
          else
            "#{head}; if another travelog lays it down, retrace that travelog with travelog:, to: " \
              "#{name}#{out_of_sight_note(checkpoint)}"
          end
        end

        # Where a travelog sharing the checkpoint's name is declared out of
        # this retrace's sight, since naming one in `to:` walks for a
        # checkpoint instead; empty when none is.
        def out_of_sight_note(checkpoint)
          places = @travelogs.declared_out_of_sight(checkpoint).join("; ")
          return "" if places.empty?

          name = checkpoint.inspect
          "; #{name} is also a travelog, declared in #{places}, none of which is visible from here"
        end

        def check_stage!(travelog, stage)
          journey = @scout.journey
          standing_on_it = journey.cursor == stage
          label = stage.inspect
          return if standing_on_it && !journey.error?
          return fail_reaching(travelog, "reached #{label} snagged") if standing_on_it

          fail_reaching(travelog, "never reached #{label}; #{@scout.standing}")
        end

        def check_finish!(travelog, ends_at)
          return check_ends_at!(travelog, ends_at) if ends_at
          return if @scout.journey.finished?

          fail_reaching(travelog, "was to finish; #{@scout.standing} instead")
        end

        def check_ends_at!(travelog, ends_at)
          journey = @scout.journey
          return if journey.cursor == ends_at && !journey.error?

          fail_reaching(travelog, "was to end at #{ends_at.inspect}; #{@scout.standing} instead")
        end

        # Chains the snagging exception as `cause:`. A snapshot root's `error:`
        # may be any value, and `raise` takes only an `Exception` as a cause.
        def fail_reaching(travelog, detail)
          journey = @scout.journey
          error = journey.error
          raise RetraceFailed.new(
            "travelog #{travelog.name.inspect} #{detail}", stage: journey.cursor,
            outcome: @scout.outcome, journal: @scout.journal
          ), cause: (error if error.is_a?(Exception))
        end
      end
    end
  end
end
