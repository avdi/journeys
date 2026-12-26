# frozen_string_literal: true

# The bench's reading of a finished example: the failure appendix, the
# passthrough guarantee, the findings posture (what each finding says and
# which ones raise), and the report to the sweep. Mixed into
# `JourneyTestBench`, so each method reads the example's scouts through the
# bench's own accessors.
module JourneyTestBenchFindings
  private

  # Appended once, to whichever exception actually failed the example,
  # rather than raised — a fresh raise here would replace the real failure
  # instead of explaining it. Takes the exception itself rather than
  # `example.exception`, because a finding raised from inside this file's
  # own `config.after` block (below) is not yet that — RSpec only records
  # it there once the hook has finished raising, which is too late to
  # still be inside this method. Every stand-in ask and every seam crossed
  # on the last scout touched, in order, so a failure far from its cause
  # still points home.
  def journey_bench_append_failure_appendix!(exception)
    scout = journey_bench_scouts.last
    return unless scout

    appendix = journey_bench_failure_appendix(scout)
    exception.define_singleton_method(:message) { "#{super()}\n\n#{appendix}" }
  end

  # :reek:FeatureEnvy — assembling the appendix out of the scout's own
  # journal is the job.
  def journey_bench_failure_appendix(scout)
    (["Stand-ins asked:"] + journey_bench_stand_in_lines(scout) +
      ["Seams crossed:"] + journey_bench_crossing_lines(scout)).join("\n")
  end

  def journey_bench_stand_in_lines(scout)
    asked = scout.journal.stand_ins_asked
    return ["  (none)"] if asked.empty?

    asked.map {|key, message| "  #{key}.#{message}" }
  end

  def journey_bench_crossing_lines(scout)
    crossings = scout.journal.crossings
    return ["  (none)"] if crossings.empty?

    crossings.map {|crossing| journey_bench_crossing_line(crossing) }
  end

  # A change the world made reads as its label, under the stage the journal
  # last saw: the trial it followed.
  def journey_bench_crossing_line(crossing)
    stage = crossing.stage
    return "  [#{stage.inspect}] #{crossing.kind}:#{crossing.written} (#{crossing.rung})" unless
      crossing.kind == :meanwhile

    "  [#{stage ? stage.inspect : 'before any stage'}] meanwhile: #{crossing.payload[:label]}"
  end

  # Every name any scout touched this example ever opened must show a
  # crossing that fell through — read straight off the journal rather than
  # the `:need_resolved` listener event: the mere existence of a
  # `:passthrough`-rung `:need` crossing already proves the
  # journey's own default ran, since `via_passthrough` returns `UNSET` and a
  # stage that read past that without raising `UnmetNeed` got the default's
  # own value.
  def journey_bench_run_passthrough_guarantee!
    journey_bench_scouts.each do |scout|
      scout.journal.crossings(kind: :passthrough).map(&:key).uniq.each do |name|
        journey_bench_assert_fell_through!(scout, name)
      end
    end
  end

  def journey_bench_assert_fell_through!(scout, name)
    return if journey_bench_fell_through?(scout, name)

    kind = journey_bench_seam_kind(name)
    suffix = scout.journey ? "" : "; the example never called retrace"
    raise RSpec::Expectations::ExpectationNotMetError,
          "#{kind} #{name.inspect} never fell through to its default#{suffix}"
  end

  # :reek:DuplicateMethodCall — two different crossings, each asked its own
  # rung once; reading `.rung` is the whole check.
  def journey_bench_fell_through?(scout, name)
    journal = scout.journal
    journal.crossings(kind: :need, key: name).any? {|crossing| crossing.rung == :passthrough } ||
      journal.enacted(name).any? {|crossing| crossing.rung == :ran } ||
      journal.excursed(name)&.rung == :drove
  end

  # :reek:ManualDispatch — a seam-kind declaration lives on the journey
  # class only when its macro has been reached; the message this decorates
  # is best-effort wording, never a check the seam actually exists.
  def journey_bench_seam_kind(name)
    declarations = { journey_needs: "need", journey_enactments: "enactment", journey_excursions: "excursion" }
    declarations.each do |reader, kind|
      return kind if described_class.respond_to?(reader) && described_class.public_send(reader).key?(name)
    end
    "need"
  end

  # The seven findings, ridden through `Diagnostics.complain` (the same
  # `Complaint`/`report` funnel every registered diagnostic uses) so a
  # `:raise` reads as the same kind of failure a shadowed-need or step-cap
  # complaint does. A `generated: true` example's own findings go straight to
  # the sweep instead (`journey_bench_report_to_sweep!`) — never through
  # `Diagnostics`, since a generated example's own contract is only ever the
  # `Retrace` chain reaching where the story said it would. Only a scout that
  # actually started driving a journey is in scope here — an example that
  # only ever touched `provide` lazily creates a scout as a side effect, and
  # that scout never retracing is not a finding about it, since nothing was
  # ever asked to read anything on it.
  def journey_bench_run_findings_posture!(example)
    return if example.metadata[:generated]

    journey_bench_scouts.select(&:journey).each do |scout|
      scout.journal.findings.each {|finding| journey_bench_complain(finding, scout) }
    end
  end

  # :reek:DuplicateMethodCall — `finding.kind` names the message and looks up
  # its own posture; one finding, read twice for two different questions.
  def journey_bench_complain(finding, scout)
    said = Journeys::Journey::Diagnostics::Finding.new(
      diagnostic: finding.kind, message: journey_bench_finding_message(finding, scout)
    )
    Journeys::Journey::Diagnostics.complain(said, mode: JourneyTestBenchSupport::FINDING_MODES.fetch(finding.kind))
  end

  # `provision_unread`, `accompany_unread`, `stand_in_asked` and `fault_unfired` are the findings
  # this bench can name a likely typo for — each carries a name that was
  # supposed to match something else the run actually crossed. The other two
  # (`:archetype_answered`, `:untagged_passthrough`) already name the whole of what
  # happened in their `kind`/`key`/`stage`, so the generic sentence stands.
  #
  # `stage:` is always nil for `provision_unread` and `accompany_unread` — each is journaled
  # before any stage has run — so naming it would only ever say "at nil",
  # which tells a reader nothing; naming that nothing ever read it, and what
  # might have been meant instead, is what actually helps there.
  # :reek:FeatureEnvy — building a finding's own message out of its own
  # fields is the job.
  # :reek:DuplicateMethodCall — `finding.key` is the name a suggestion is
  # checked against, beside the address the message prints; two different
  # questions about the same field.
  def journey_bench_finding_message(finding, scout)
    kind = finding.kind
    address = finding.reported
    stage = finding.stage.inspect
    suggestion = journey_bench_did_you_mean(finding.key, scout)
    case kind
    when :provision_unread
      hint = journey_bench_accompany_hint(finding.key)
      "provision_unread #{address} — nothing ever read it#{suggestion}#{hint}"
    when :accompany_unread then journey_bench_accompany_unread_message(finding, scout)
    when :stand_in_asked
      "stand_in_asked #{address} at #{stage} — asked ##{finding.payload[:message]}, " \
      "and nothing provided it#{suggestion}; #{journey_bench_stand_in_hint(finding, stage)}"
    when :archetype_answered
      "archetype_answered #{address} at #{stage}"
    when :fault_unfired then journey_bench_fault_unfired_message(finding, scout)
    when :transact_replayed
      "transact_replayed #{address} — the ledger answered it from an earlier walk, so the provision " \
      "was never read; provide it before the walk that first asks it, or drop it"
    else "#{kind} #{address} at #{stage}"
    end
  end

  # An `accompany` names a companion, so the suggestion is a companion the
  # scout read.
  def journey_bench_accompany_unread_message(finding, scout)
    suggestion = journey_bench_did_you_mean(finding.key, scout, kinds: %i[companion])
    "accompany_unread #{finding.key.inspect} — nothing ever read it#{suggestion}"
  end

  # A fault is scripted on a need or an enactment, so either may be the name
  # it meant.
  # :reek:FeatureEnvy — building a finding's own message out of its own
  # fields is the job.
  def journey_bench_fault_unfired_message(finding, scout)
    payload = finding.payload
    return journey_bench_exit_fault_unfired_message(finding) if payload[:after]

    address = finding.reported
    hint = payload[:after_effect] ? "; after_effect: faults fire only on enactments" : ""
    suggestion = journey_bench_did_you_mean(finding.key, scout, kinds: %i[need enactment])
    "fault_unfired #{address} — #{finding.address.reported_call(:fail_at)} never fired; nothing crossed " \
      "#{address} after it was scripted#{hint}#{journey_bench_enactment_hint(finding, scout)}#{suggestion}"
  end

  # A stage's exit is crossed only by a body that returns, so the finding
  # says what else a stage can do.
  def journey_bench_exit_fault_unfired_message(finding)
    stage = finding.reported
    call = finding.address.reported_call(:fail_at, "after: :body")
    "fault_unfired #{stage} — #{call} never fired; it fires once #{stage}'s body returns, and no body of " \
      "#{stage} returned after it was scripted: a stage that throws its outcome (fail!, a wait) or raises " \
      "never reaches its exit"
  end

  def journey_bench_enactment_hint(finding, scout)
    Journeys::Journey::TestBench::HandoverHint.new(finding, scout.journal).to_s
  end

  # A companion provided by mistake is the likeliest `provision_unread` once
  # a journey's collaborators are companions.
  def journey_bench_accompany_hint(name)
    return "" unless journey_bench_companion?(name)

    " — #{name.inspect} is a companion of #{described_class}; accompany it"
  end

  def journey_bench_provide_hint(finding, stage)
    provide = finding.address.reported_call(:provide)
    "#{provide} { ... } if #{stage} needs a real value"
  end

  # A time need the spec never stated is stated by the spec, whatever the
  # stage does with it (ADR-0040).
  # :reek:FeatureEnvy — a hint is worded from the finding it hints at.
  def journey_bench_stand_in_hint(finding, stage)
    return journey_bench_provide_hint(finding, stage) unless finding.payload[:hint] == :state_time

    provide = finding.address.reported_call(:provide)
    "A Time need in an isolated spec is stated by the spec: #{provide} { ... }"
  end

  # The dictionary is every name of `kinds` this run actually crossed — not
  # every name the class merely declares, since an inline need's name lives
  # nowhere else the bench could ask — so a suggestion is never for a name
  # nothing here would have accepted either.
  def journey_bench_did_you_mean(key, scout, kinds: %i[need])
    names = kinds.flat_map {|kind| scout.journal.crossings(kind:).map(&:key) }.uniq - [key]
    match = DidYouMean::SpellChecker.new(dictionary: names).correct(key).first
    match ? " — did you mean #{match.inspect}?" : ""
  end

  # What a scout did, reported to the sweep once the example is known to
  # have passed. A red example — whatever raised it, a real assertion or a
  # `Diagnostics.complain(mode: :raise)` finding above — reports nothing;
  # `config.after`'s own ordering (below) is what guarantees that.
  # :reek:FeatureEnvy — reporting a scout's own trials and findings to the sweep
  # in the sweep's own vocabulary is the job.
  # :reek:DuplicateMethodCall — `example.metadata`/`scout.journey_class` each
  # answer two different questions (which example, which scout) asked once
  # per trial loop and once for the whole example.
  def journey_bench_report_to_sweep!(example)
    sweep = JourneyTestBenchSupport.sweep
    generated = example.metadata[:generated] == true
    journey_bench_scouts.select(&:journey).each do |scout|
      journal = scout.journal
      journal.trials.each do |trial|
        sweep.record_trial(journey_class: scout.journey_class, stage: trial.key,
                           passthrough: trial.payload[:passthrough], outcome: trial.rung,
                           generated:, hand_waved: journal.hand_waved_in(trial))
      end
      journal.findings.each do |finding|
        sweep.record_seam(journey_class: scout.journey_class, stage: finding.stage,
                          kind: finding.kind, name: finding.key, generated:)
      end
    end
    sweep.record_default_walk(described_class) if example.metadata[:travelog] == :default
  end
end

module JourneyTestBenchSupport
  # The table backing the seven findings above, and the one place each one's
  # posture is decided: `:archetype_answered` warns rather than raises.
  # Not registered with `Diagnostics.register` (contrast the framework's own
  # `:step_cap`/`:no_shadowed_needs`/etc):
  # `Diagnostics.registry` is a single process-wide table an existing spec
  # (`journey/diagnostics_spec.rb`) asserts the exact contents of, and none
  # of the seven bench findings corresponds to a `journey_notify` event a
  # generic outfit listener could observe anyway — each is read off a scout's
  # own journal, after the fact, by `journey_bench_run_findings_posture!`
  # above. `Diagnostics.complain` (the same `Complaint`/`report` funnel
  # every registered diagnostic raises or warns through) is what actually
  # rides the posture; the mode per finding is this table's own to know.
  FINDING_MODES = {
    stand_in_asked: :raise,
    archetype_answered: :warn,
    provision_unread: :raise,
    transact_replayed: :raise,
    accompany_unread: :raise,
    untagged_passthrough: :warn,
    fault_unfired: :raise
  }.freeze
end
