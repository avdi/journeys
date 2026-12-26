# frozen_string_literal: true

require "spec_helper"
require "journeys/sweep"
require "journeys/rspec/journey_sweep"

RSpec.describe Journeys::Journey::Sweep do
  # :reek:UtilityFunction — a spec-local fixture builder; no instance state.
  def journey_class(name = "SweepSubject", &body)
    klass = Class.new do
      include Journeys::Journey

      snapshot :completion
      stage def call_transcriber = @completion = completion
      stage def interpret = nil

      need(:cutoff) { :yesterday }
      need(:completion) { :done }
      enact(:confirm_items) { nil }
      excursion(:fetch_episodes) { nil }
    end
    klass.class_eval(&body) if body
    stub_const(name, klass)
    klass
  end

  # :reek:UtilityFunction — see above.
  def trial(stage:, journey_class: "SweepSubject", **said)
    { journey_class:, stage:, passthrough: [], outcome: :committed,
      generated: false, hand_waved: [] }.merge(said)
  end

  # Every stage walked on its own **and** every edge passed through where it
  # resolves, plus one full walk: the record a clean atlas is made of. A
  # stage carries both kinds — a bare trial that answers what the stage does,
  # and a trial per seam that answers what the default behind it does.
  def accounted(**said)
    { trials: [trial(stage: :embark),
               trial(stage: :call_transcriber),
               trial(stage: :call_transcriber,
                     passthrough: %i[completion cutoff confirm_items fetch_episodes]),
               trial(stage: :interpret),
               trial(stage: :arrive)],
      inline_reads: [read(:call_transcriber, :completion), read(:call_transcriber, :cutoff)],
      full_walks: ["SweepSubject"] }.merge(said)
  end

  # A need names no stage, so the suite watching its default run is the only
  # record of where it was read.
  # :reek:UtilityFunction — a spec-local fixture builder; no instance state.
  def read(stage, name) = { journey_class: "SweepSubject", stage:, name: }

  # The reads a clean record holds, and the ones said besides.
  def watching(*reads) = { inline_reads: accounted[:inline_reads] + reads }

  # A stage's **seam** trial, rewritten. Where a stage has both kinds, the bare
  # trial beside it stands: rewriting that one would take the stage's own
  # account away as a side effect of saying something about one of its edges.
  # A stage with only a bare trial has that one rewritten.
  # :reek:ControlParameter — naming the stage to rewrite is the point.
  # :reek:FeatureEnvy — picking which fixture trial to rewrite out of the
  # clean set is the job.
  def except(stage, **said)
    record = accounted
    entries = record[:trials]
    at_stage = entries.select {|entry| entry[:stage] == stage }
    target = at_stage.find {|entry| !entry[:passthrough].empty? } || at_stage.first
    record.merge(trials: entries.map {|entry|
      entry.equal?(target) ? entry.merge(said) : entry
    })
  end

  def sweeping(klass = journey_class, scope: nil, **said)
    described_class.new(atlas: [klass], walked: accounted(**said),
                        **(scope ? { scope: } : {})).tap(&:traverse!)
  end

  def sentences(sweep) = sweep.findings.map {|finding| "#{finding.label}  #{finding.sentence}" }

  describe "a clean atlas" do
    it "accounts for every stage, edge and walk" do
      sweep = sweeping

      expect(sweep.findings).to be_empty
      expect(sweep).to be_all_accounted_for
    end

    it "says so under the sweep's own heading" do
      expect(sweeping.to_s).to eq("== Journey sweep ==\nEvery stage, edge, and walk accounted for.\n")
    end
  end

  describe "what the atlas cannot account for" do
    it "names a stage no trial walked" do
      dropped = accounted[:trials].reject {|entry| entry[:stage] == :interpret }
      sweep = sweeping(trials: dropped)

      expect(sentences(sweep)).to eq([":interpret  no trial walked this stage"])
    end

    it "names a read never passed through under the stage that resolved it" do
      sweep = described_class.new(
        atlas: [journey_class],
        walked: except(:call_transcriber, passthrough: %i[cutoff confirm_items fetch_episodes])
      )
      sweep.traverse!

      expect(sentences(sweep))
        .to eq([":call_transcriber  read :completion never passed through"])
    end

    it "names an enactment never passed through, at the stage that handed it over" do
      walked = except(:call_transcriber, passthrough: %i[completion cutoff fetch_episodes])
        .merge(enacted: [{ journey_class: "SweepSubject", stage: :interpret,
                           name: :confirm_items }])
      sweep = described_class.new(atlas: [journey_class], walked:)
      sweep.traverse!

      expect(sentences(sweep))
        .to eq([":interpret  enactment :confirm_items never passed through"])
    end

    it "names an excursion never passed through, at the stage that drove it" do
      walked = except(:call_transcriber, passthrough: %i[completion cutoff confirm_items])
        .merge(excursed: [{ journey_class: "SweepSubject", stage: :interpret,
                            name: :fetch_episodes }])
      sweep = described_class.new(atlas: [journey_class], walked:)
      sweep.traverse!

      expect(sentences(sweep))
        .to eq([":interpret  excursion :fetch_episodes never passed through"])
    end

    it "names a class nobody walked end to end" do
      sweep = sweeping(full_walks: [])

      expect(sentences(sweep)).to eq(["(whole)  the :default walk did not reach its end"])
    end
  end

  describe "a need declared fresh" do
    it "charts no read for a fresh need the suite never watched resolve" do
      klass = journey_class { need(:roll, fresh: true) { 4 } }

      expect(sweeping(klass).findings).to be_empty
    end

    it "charts a fresh need as a read where the suite watched its default resolve" do
      klass = journey_class { need(:roll, fresh: true) { 4 } }

      expect(sentences(sweeping(klass, **watching(read(:interpret, :roll)))))
        .to eq([":interpret  read :roll never passed through"])
    end
  end

  describe "a need sharing another's default" do
    def sharing_class(&body)
      journey_class {
        need(:now, fresh: true) { 1 }
        need(:time_x, default_of: :now)
        class_eval(&body) if body
      }
    end

    it "lists the sharer's read as inventory through its source, without counting it" do
      sweep = sweeping(sharing_class, **watching(read(:interpret, :time_x)))

      expect(sentences(sweep))
        .to eq([":interpret  reads :time_x through :now's default, proven where :now is declared"])
      expect(sweep).to be_all_accounted_for
      expect(sweep.tally).to eq("Every stage, edge, and walk accounted for.")
    end

    it "names the root of a chain as the source, not its direct link" do
      sweep = sweeping(sharing_class { need(:time_y, default_of: :time_x) },
                       **watching(read(:interpret, :time_x), read(:interpret, :time_y)))

      expect(sweep.findings.to_h {|finding| [finding.name, finding.source] })
        .to eq(time_x: :now, time_y: :now)
    end

    it "lists nothing for a sharer a trial passed through at its stage" do
      trials = accounted[:trials] + [trial(stage: :interpret, passthrough: [:time_x])]

      expect(sweeping(sharing_class, trials:, **watching(read(:interpret, :time_x))).findings).to be_empty
    end

    it "still holds a read beside it that shares nothing to account" do
      walked = except(:call_transcriber, passthrough: %i[completion confirm_items fetch_episodes])
      sweep = sweeping(sharing_class, **walked,
                                      inline_reads: walked[:inline_reads] + [read(:interpret, :time_x)])

      expect(sweep.findings.map {|finding| [finding.kind, finding.name] })
        .to contain_exactly(%i[unopened_read cutoff], %i[shared_default time_x])
    end

    it "still holds the source to account when the class reads it unopened" do
      watched = { inline_reads: [{ journey_class: "SweepSubject", stage: :interpret, name: :now }] }

      expect(sentences(sweeping(sharing_class, **watched)))
        .to include(":interpret  read :now never passed through")
    end

    it "credits nothing when the chain's root is a need the class does not declare" do
      klass = journey_class { need(:time_z, default_of: :never_declared) }

      expect(sweeping(klass, **watching(read(:interpret, :time_z))).findings.map {|finding|
        [finding.kind, finding.name]
      }).to eq([%i[unopened_read time_z]])
    end

    it "credits nothing when the chain's root declares no block of its own" do
      klass = journey_class {
        need(:now, fresh: true)
        need(:time_x, default_of: :now)

        def now! = 1
      }

      expect(sweeping(klass, **watching(read(:interpret, :time_x))).findings.map {|finding|
        [finding.kind, finding.name]
      }).to eq([%i[unopened_read time_x]])
    end

    it "credits nothing when the chain is a cycle" do
      klass = journey_class {
        need(:time_p, default_of: :time_q)
        need(:time_q, default_of: :time_p)
      }

      watched = watching(read(:interpret, :time_p), read(:interpret, :time_q))

      expect(sweeping(klass, **watched).findings.map {|finding| [finding.kind, finding.name] })
        .to contain_exactly(%i[unopened_read time_p], %i[unopened_read time_q])
    end
  end

  describe "a stage rehearsed only through its seams" do
    it "says the stage has no trial of its own" do
      only_seams = accounted[:trials].reject {|entry|
        entry[:stage] == :call_transcriber && entry[:passthrough].empty?
      }
      sweep = sweeping(trials: only_seams)

      expect(sweep.findings.map {|finding| [finding.label, finding.sentence] })
        .to include([":call_transcriber", "no trial outside a passthrough group"])
    end

    it "holds it to account, since a seam-only stage is unverified" do
      only_seams = accounted[:trials].reject {|entry|
        entry[:stage] == :call_transcriber && entry[:passthrough].empty?
      }

      expect(sweeping(trials: only_seams)).not_to be_all_accounted_for
    end

    it "says nothing about a stage walked bare as well as through its seams" do
      expect(sweeping.findings.map(&:kind)).not_to include(:unrehearsed)
    end
  end

  describe "a need every trial at a stage hand-waved" do
    it "names the need when every trial at the stage met a stand-in or archetype for it" do
      trials = accounted[:trials].map {|entry|
        entry[:stage] == :embark ? entry.merge(hand_waved: [:cutoff]) : entry
      }
      sweep = sweeping(trials:)

      expect(sentences(sweep))
        .to eq([":embark  every trial met a stand-in or archetype for :cutoff"])
    end

    it "stays quiet when only some of the stage's trials hand-waved the need" do
      trials = accounted[:trials].map {|entry|
        entry[:stage] == :call_transcriber && entry[:passthrough].empty? ? entry.merge(hand_waved: [:cutoff]) : entry
      }
      sweep = sweeping(trials:)

      expect(sweep.findings.map(&:kind)).not_to include(:hand_waved)
    end
  end

  describe "an untagged passthrough" do
    it "is reported but does not count toward the tally" do
      sweep = sweeping(untested_seams: [{ journey_class: "SweepSubject", stage: :call_transcriber,
                                          kind: :untagged_passthrough, name: :completion,
                                          generated: false }])

      expect(sentences(sweep))
        .to eq([":call_transcriber  passed :completion through in an example body; " \
                "tag it passthrough: :completion"])
      expect(sweep.tally).to eq("Every stage, edge, and walk accounted for.")
    end

    it "does not hold a run to account for it" do
      sweep = sweeping(untested_seams: [{ journey_class: "SweepSubject", stage: :call_transcriber,
                                          kind: :untagged_passthrough, name: :completion,
                                          generated: false }])

      expect(sweep).to be_all_accounted_for
    end
  end

  describe "what the sweep is about" do
    it "leaves the framework's own journeys out of it" do
      sweep = described_class.new(atlas: [described_class])
      sweep.traverse!

      expect(sweep.charts).to be_empty
    end

    it "leaves anonymous spec fixtures out of it" do
      sweep = described_class.new(atlas: [Class.new { include Journeys::Journey }])
      sweep.traverse!

      expect(sweep.charts).to be_empty
    end

    it "leaves out a class no constant names any more" do
      klass = journey_class("VanishedSubject")
      hide_const("VanishedSubject")
      sweep = described_class.new(atlas: [klass])
      sweep.traverse!

      expect(sweep.charts).to be_empty
    end
  end

  describe "a journey's companions" do
    def swept_with(klass)
      described_class.new(atlas: [klass],
                          walked: except(:call_transcriber, passthrough: %i[confirm_items fetch_episodes]))
        .tap(&:traverse!)
    end

    it "charts them as inventory" do
      klass = journey_class { companion(:courier) { :real_courier } }

      expect(swept_with(klass).charts.map(&:companions)).to eq([[:courier]])
    end

    it "finds exactly what it finds for the same class without them" do
      without = sentences(swept_with(journey_class))
      with = sentences(swept_with(journey_class { companion(:courier) { :real_courier } }))

      expect(without).to eq([":call_transcriber  read :completion never passed through",
                             ":call_transcriber  read :cutoff never passed through"])
      expect(with).to eq(without)
    end

    it "finds nothing in an unread accompany the bench reported" do
      sweep = sweeping(untested_seams: [{ journey_class: "SweepSubject", stage: nil,
                                          kind: :accompany_unread, name: :courier,
                                          generated: false }])

      expect(sweep.findings).to be_empty
      expect(sweep).to be_all_accounted_for
    end
  end

  describe "an abstract journey" do
    it "answers for nothing on its own, leaving the itinerary to a descendant" do
      abstract_klass = journey_class("AbstractSweepSubject") { abstract }
      concrete_klass = Class.new(abstract_klass)
      stub_const("ConcreteSweepSubject", concrete_klass)

      sweep = described_class.new(atlas: [abstract_klass, concrete_klass])
      sweep.traverse!

      expect(sweep.charts.map {|chart| chart.journey_class.name }).to eq(["ConcreteSweepSubject"])
    end

    it "is charted nowhere, and accounts for nothing, when it has no descendant" do
      abstract_klass = journey_class("AbstractSweepSubject") { abstract }

      sweep = described_class.new(atlas: [abstract_klass])
      sweep.traverse!

      expect(sweep.charts).to be_empty
      expect(sweep.findings).to be_empty
    end
  end

  describe "the report" do
    it "puts one block per class over the tally and a skeleton per strict finding" do
      dropped = accounted[:trials].reject {|entry| entry[:stage] == :interpret }
      sweep = sweeping(trials: dropped)

      expect(sweep.to_s).to eq(<<~REPORT)
        == Journey sweep ==
        SweepSubject
          :interpret                   no trial walked this stage

        1 stage, 0 edges, 0 walks unaccounted for.

        it "…" do
          expect(walk(:interpret)).to …
        end
      REPORT
    end

    it "nests a passthrough group inside the stage that resolves the edge" do
      sweep = described_class.new(atlas: [journey_class],
                                  walked: except(:call_transcriber,
                                                 passthrough: %i[completion confirm_items fetch_episodes]))
      sweep.traverse!

      expect(sweep.to_s).to include(<<~SKELETON.chomp)
        passthrough :cutoff do
          it "…" do
            expect(walk(:call_transcriber)).to …
          end
        end
      SKELETON
    end

    it "skeletons a hand-waved finding as a provide to write" do
      trials = accounted[:trials].map {|entry|
        entry[:stage] == :embark ? entry.merge(hand_waved: [:cutoff]) : entry
      }
      sweep = sweeping(trials:)

      expect(sweep.to_s).to include("provide(:cutoff) { … }")
    end

    it "skeletons a missing walk as a travelog to write" do
      sweep = sweeping(full_walks: [])

      expect(sweep.to_s).to include(<<~SKELETON.chomp)
        RSpec.describe SweepSubject, type: :journey do
          subject(:sweep_subject) { … }

          travelog :default do
            traverse
          end
        end
      SKELETON
    end

    # A `type: :journey` group already existing, its bare traverse!/traverse
    # never recording a trial, is the more common cause once an author has any
    # coverage at all — the skeleton alone reads as the whole fix even though
    # it fixes nothing pasted on top of that group.
    it "warns that an existing bare traverse!/traverse group needs no new skeleton" do
      sweep = sweeping(full_walks: [])

      expect(sweep.to_s).to include("If a type: :journey group already exists here")
    end

    it "prints a shared default's line and closes clean" do
      klass = journey_class {
        need(:now, fresh: true) { 1 }
        need(:time_x, default_of: :now)
      }

      expect(sweeping(klass, **watching(read(:interpret, :time_x))).to_s).to eq(<<~REPORT)
        == Journey sweep ==
        SweepSubject
          :interpret                   reads :time_x through :now's default, proven where :now is declared

        Every stage, edge, and walk accounted for.
      REPORT
    end

    it "closes with the clean line when nothing strict is left standing" do
      sweep = sweeping(untested_seams: [{ journey_class: "SweepSubject", stage: :call_transcriber,
                                          kind: :untagged_passthrough, name: :completion,
                                          generated: false }])

      expect(sweep.to_s).to end_with("Every stage, edge, and walk accounted for.\n")
    end
  end

  describe "what strictness means" do
    it "holds every finding to account" do
      sweep = sweeping(trials: [], full_walks: [])

      expect(sweep.findings).to all(be_strict)
      expect(sweep).not_to be_all_accounted_for
    end

    it "reports an untagged passthrough without holding it to account" do
      sweep = sweeping(untested_seams: [{ journey_class: "SweepSubject", stage: :call_transcriber,
                                          kind: :untagged_passthrough, name: :completion,
                                          generated: false }])

      expect(sweep.findings.map(&:kind)).to eq([:untagged])
      expect(sweep).to be_all_accounted_for
    end
  end

  describe "strict mode" do
    # The suite-wide enforcement in `after(:suite)` reads this same variable
    # long after these examples finish, so each example says what it wants and
    # hands back whatever the run was started with.
    def asking_for(mode)
      outside = ENV.fetch("JOURNEY_SWEEP", nil)
      ENV["JOURNEY_SWEEP"] = mode
      yield
    ensure
      ENV["JOURNEY_SWEEP"] = outside
    end

    def under_strict(&) = asking_for("strict", &)

    def without_strict(&) = asking_for(nil, &)

    it "refuses the run with the tally when a strict finding stands" do
      sweep = sweeping(trials: [], full_walks: [])
      allow(JourneySweep).to receive(:whole_suite?).and_return(true)

      under_strict do
        expect { JourneySweep.enforce(sweep) }.to raise_error(sweep.tally)
      end
    end

    it "lets a run whose only finding is an untagged passthrough through" do
      sweep = sweeping(untested_seams: [{ journey_class: "SweepSubject", stage: :call_transcriber,
                                          kind: :untagged_passthrough, name: :completion,
                                          generated: false }])
      allow(JourneySweep).to receive(:whole_suite?).and_return(true)

      under_strict { expect { JourneySweep.enforce(sweep) }.not_to raise_error }
    end

    it "warns rather than refusing when the run was only part of the suite" do
      sweep = sweeping(trials: [], full_walks: [])
      allow(JourneySweep).to receive(:whole_suite?).and_return(false)

      under_strict do
        expect { JourneySweep.enforce(sweep) }
          .to output(/partial run; sweep not enforced/).to_stderr
      end
    end

    it "stays out of the way when the mode was never asked for" do
      sweep = sweeping(trials: [], full_walks: [])

      without_strict do
        expect { JourneySweep.enforce(sweep) }.not_to raise_error
      end
    end
  end

  # `touched?` is the narrower question `JourneySweep.scope_for_this_run`
  # asks a partial run's own record, in place of the whole-suite question
  # "did anything walk this class" — a class this run never even loaded is
  # neither, and only this predicate can tell the two apart.
  describe Journeys::Journey::Sweep::Record do
    describe "#touched?" do
      it "is true for a class recorded only through a trial" do
        record = described_class.from(trials: [{ journey_class: "Touched", stage: :embark }])

        expect(record.touched?("Touched")).to be(true)
      end

      it "is true for a class recorded only through an untested seam" do
        record = described_class.from(untested_seams: [
          { journey_class: "Touched", stage: :embark, kind: :provision_unread, name: :cutoff }
        ])

        expect(record.touched?("Touched")).to be(true)
      end

      it "is false for a class this run recorded nothing at all for" do
        record = described_class.from(trials: [{ journey_class: "Touched", stage: :embark }])

        expect(record.touched?("NeverLoaded")).to be(false)
      end
    end
  end
end
