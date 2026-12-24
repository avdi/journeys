# frozen_string_literal: true

require "spec_helper"

# `transact` (ADR-0041): an effect whose answer the journey reads, answered
# once per address for the life of the run, its answer recorded in the
# ledger beside the handover's time.
# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journey transact" do
  let(:report) { Data.define(:launched, :skipped, :partial) }
  let(:transact_error) { Journeys::Journey::StageError }
  let(:unanswerable) { Journeys::Journey::UnanswerableTransact }

  # Every shape below subclasses this, so each names itself the same way.
  let(:base) do
    Class.new do
      include Journeys::Journey
      def self.name = "TransactShape"
    end
  end

  # A probe whose effect counts its own runs and answers something fresh
  # each time, so a replay is told from a re-run by the count alone.
  let(:probe) do
    Class.new(base) do
      attr_reader :runs

      def ask(chunk) = relaunch_chunk(chunk:)

      docket unique_by: :chunk, as: Integer
      transact def relaunch_chunk!(chunk:)
        @runs = (@runs || 0) + 1
        (chunk * 1000) + @runs
      end
    end
  end

  # A one-transact shape named :result answering whatever `answer` yields.
  def answering(type, &)
    Class.new(base) do
      attr_reader :runs

      transact :result, as: type do
        @runs = (@runs || 0) + 1
        yield
      end
    end
  end

  def events_of(journey)
    events = []
    journey.journey_listeners << ->(event, _journey, **payload) { events << [event, payload] }
    events
  end

  def with_ledger(journey, data)
    journey.instance_variable_set(:@journey_enacted, Journeys::Journey::EnactedLedger.from_data(data))
    journey
  end

  describe "declaring one" do
    it "defines the bangless name a stage calls and keeps the raw effect callable" do
      journey = probe.new
      expect(journey.__send__(:relaunch_chunk!, chunk: 2)).to eq(2001)
      expect(journey.private_methods).to include(:relaunch_chunk)
    end

    it "is listed with the enactments, holding no input annotations unless it declares them" do
      declaration = probe.journey_enactments.fetch(:relaunch_chunk)
      expect([declaration.transact?, declaration.given]).to eq([true, nil])
    end

    it "takes a block form" do
      expect(answering(Integer) { 42 }.new.__send__(:result)).to eq(42)
    end

    it "merges a bare re-declaration's options, keeping as:" do
      shape = Class.new(base) do
        docket as: Integer
        transact def tally!(item_id:) = item_id
        transact :tally, unique_by: :item_id
      end
      declaration = shape.journey_enactments.fetch(:tally)
      expect([declaration.unique_by, declaration.transact?]).to eq([:item_id, true])
    end

    it "requires as:" do
      expect { Class.new(base) { transact(:tally) { 1 } } }
        .to raise_error(ArgumentError, /transact :tally for TransactShape: as: \(or to:\) is required/)
    end

    {
      "String" => String, "a String subclass" => Class.new(String), "Hash" => Hash,
      "an Array of Integers" => [Integer], "Array" => Array, "Object" => Object,
      "a Struct" => Struct.new(:total), "a lambda" => ->(_value) { true }, "nil" => nil,
      "Data itself" => Data, "Float" => Float, "TrueClass" => TrueClass
    }.each do |label, type|
      it "refuses #{label} as an answer type where it is declared" do
        expect { Class.new(base) { transact(:tally, as: type) { 1 } } }
          .to raise_error(ArgumentError,
                          /\Atransact :tally: as: .* is no answer type\. An answer is the receipt of an/)
      end
    end

    it "admits an Integer, a Symbol, and a Data report" do
      [Integer, Symbol, report].each do |type|
        expect { Class.new(base) { transact(:tally, as: type) { 1 } } }.not_to raise_error
      end
    end

    it "refuses an answer of another class before a narrowed archetype judges it, recording the handover" do
      positive_total = Class.new(Journeys::Archetype) { def ===(value) = value.total.positive? }
      tallied = Data.define(:total)
      tallied.define_singleton_method(:to_archetype) { positive_total.new }
      journey = answering(tallied) { nil }.new

      expect { journey.__send__(:result) }
        .to raise_error(unanswerable, /answered NilClass, which is not a/) {|error|
          expect(error).to have_attributes(transact: :result, refusal: :answer_refused)
        }
      expect { journey.__send__(:result) }.to raise_error(unanswerable, /no answer recorded/) {|error|
        expect(error).to have_attributes(transact: :result, refusal: :no_answer_recorded)
      }
      expect(journey.runs).to eq(1)
    end

    it "holds a Data report to its own archetype" do
      positive_total = Class.new(Journeys::Archetype) { def ===(value) = value.total.positive? }
      tallied = Data.define(:total)
      tallied.define_singleton_method(:to_archetype) { positive_total.new }

      expect { answering(tallied) { tallied.new(total: 0) }.new.__send__(:result) }
        .to raise_error(unanswerable, /answered .*, which is not a .* of Integers and flags/)
      expect(answering(tallied) { tallied.new(total: 2) }.new.__send__(:result)).to eq(tallied.new(total: 2))
    end

    it "refuses an option nothing reads" do
      expect { Class.new(base) { transact(:tally, as: Integer, within: 3) { 1 } } }
        .to raise_error(ArgumentError, /transact :tally: unknown option\(s\) \[:within\]/)
    end

    it "refuses a transact over an enactment of the same name" do
      expect {
        Class.new(base) do
          enact def tally! = nil
          transact :tally, as: Integer
        end
      }.to raise_error(ArgumentError,
                       /transact :tally on TransactShape: :tally is already declared with enact/)
    end

    it "refuses an enactment over a transact of the same name" do
      expect {
        Class.new(base) do
          transact(:tally, as: Integer) { 1 }
          enact :tally, guaranteed: true
        end
      }.to raise_error(ArgumentError,
                       /enact :tally on TransactShape: :tally is already declared with transact/)
    end

    it "refuses a transact as a stage, whose return nothing reads" do
      expect { Class.new(base) { stage transact(:tally, as: Integer) { 1 } } }
        .to raise_error(ArgumentError, /stage :tally for TransactShape: :tally is a transact/)
    end

    it "refuses a transact over a stage already declared under its name" do
      expect {
        Class.new(base) do
          stage def tally = nil
          transact(:tally, as: Integer) { 1 }
        end
      }.to raise_error(ArgumentError, /stage :tally for TransactShape: :tally is a transact/)
    end

    it "refuses a transact as a diversion" do
      expect { Class.new(base) { diversion transact(:tally, as: Integer) { 1 } } }
        .to raise_error(ArgumentError, /:tally is a transact, whose answer a stage reads/)
    end

    it "refuses a declaration with no effect to run" do
      expect { Class.new(base) { transact :tally, as: Integer } }
        .to raise_error(transact_error, /transact :tally for .*: no tally!/)
    end
  end

  describe "its declared inputs" do
    # A discriminator that would itself crash on a malformed `items:`, so a
    # check that ran after it would surface as its NoMethodError instead.
    let(:shape) do
      addressed = []
      Class.new(base) do
        attr_reader :runs

        define_method(:addressed) { addressed }

        docket unique_by: ->(items:) { addressed << items and items.sum(&:abs) },
               from: { items: Archetype([Integer]) }, to: Integer
        transact def tally!(items:)
          @runs = (@runs || 0) + 1
          items.sum
        end
      end
    end

    it "refuses a wrong-typed input at the handover, before the address, the effect, and the ledger" do
      journey = shape.new

      expect { journey.__send__(:tally, items: [1, "two"]) }
        .to raise_error(transact_error,
                        /\Atransact :tally for TransactShape: payload :items is Array, which /)
      expect([journey.runs, journey.addressed, journey.enacted.to_data]).to eq([nil, [], {}])
    end

    it "refuses the same input when asked whether it was handed over, before the address is taken" do
      journey = shape.new

      expect { journey.enacted?(:tally, items: [1, "two"]) }
        .to raise_error(transact_error, /payload :items is Array, which /)
      expect(journey.addressed).to eq([])
    end

    it "answers whether it was handed over from the address's own keywords alone" do
      shape = Class.new(base) do
        docket unique_by: :chunk, from: { chunk: Integer }, to: Integer
        transact def relaunch_chunk!(chunk:, label:) = chunk + label.size
      end
      journey = shape.new
      journey.__send__(:relaunch_chunk, chunk: 3, label: "x")

      expect([journey.enacted?(:relaunch_chunk, chunk: 3), journey.enacted?(:relaunch_chunk, chunk: 4)])
        .to eq([true, false])
    end

    it "lets a well-typed input through to be addressed, run, and recorded" do
      journey = shape.new

      expect(journey.__send__(:tally, items: [1, 2])).to eq(3)
      expect([journey.runs, journey.addressed]).to eq([1, [[1, 2]]])
      expect(journey.enacted?(:tally, items: [1, 2])).to be(true)
    end
  end

  describe "asking it" do
    it "runs the effect the first time and answers what it answered" do
      journey = probe.new
      expect(journey.ask(3)).to eq(3001)
      expect(journey.runs).to eq(1)
    end

    it "replays the recorded answer at the same address without running the effect again" do
      journey = probe.new
      first = journey.ask(3)
      expect(journey.ask(3)).to eq(first)
      expect(journey.runs).to eq(1)
    end

    it "does not reach the enactor on a replay" do
      seen = []
      journey = probe.new
      journey.journey_enactor = lambda {|name, _args, kwargs, action|
        seen << [name, kwargs]
        action.call(**kwargs)
      }
      2.times { journey.ask(3) }
      expect(seen).to eq([[:relaunch_chunk, { chunk: 3 }]])
    end

    it "runs again at a different address" do
      journey = probe.new
      journey.ask(3)
      expect(journey.ask(4)).to eq(4002)
      expect(journey.runs).to eq(2)
    end

    it "records the answer beside the time, per address" do
      journey = probe.new
      journey.ask(3)
      expect(journey.enacted.to_data).to match("relaunch_chunk" => { "3" => [String, 3001] })
    end

    it "is a handover to every ledger reader" do
      journey = probe.new
      journey.ask(3)
      expect([journey.enacted?(:relaunch_chunk, chunk: 3), journey.enacted?(:relaunch_chunk, chunk: 4)])
        .to eq([true, false])
      expect(journey.enacted_at(:relaunch_chunk, chunk: 3)).to match(/\A\d{4}-\d\d-\d\dT/)
      expect(journey.enacted.entry_count(:relaunch_chunk)).to eq(1)
    end

    it "answers once per run at the name alone when no unique_by: addresses it" do
      journey = answering(Integer) { 7 }.new
      2.times { journey.__send__(:result) }
      expect([journey.runs, journey.enacted.to_data]).to match([1, { "result" => [String, 7] }])
    end

    it "refuses a unique_by: transact asked with no payload to address it" do
      shape = Class.new(base) do
        docket unique_by: :chunk, as: Integer
        transact def relaunch_chunk!(chunk: 1) = chunk
      end
      expect { shape.new.__send__(:relaunch_chunk) }
        .to raise_error(transact_error, /addressed by unique_by:, and this ask carried no payload/)
    end

    it "derives its payload from the docket" do
      shape = Class.new(base) do
        def initialize(chunk)
          super()
          @chunk = chunk
        end

        docket unique_by: :chunk, payload: -> { { chunk: @chunk } }, as: Integer
        transact def relaunch_chunk!(chunk:) = chunk * 2
      end
      journey = shape.new(21)
      expect(journey.__send__(:relaunch_chunk)).to eq(42)
      expect(journey.enacted?(:relaunch_chunk, chunk: 21)).to be(true)
    end

    it "keeps a guaranteed: promise" do
      shape = Class.new(base) do
        stage def open = open_ticket

        docket guaranteed: true, as: Integer
        transact def open_ticket! = 7
      end
      expect(shape.new.traverse!).to be_succeeded
    end

    it "leaves no entry when the effect raises, so a retry asks again" do
      calls = 0
      journey = answering(Integer) {
        calls += 1
        raise "outage" if calls == 1

        calls
      }.new
      expect { journey.__send__(:result) }.to raise_error("outage")
      expect(journey.enacted.include?(:result)).to be(false)
      expect(journey.__send__(:result)).to eq(2)
    end

    describe "an answer its type does not admit" do
      let(:shape) { answering(Integer) { "Subject: lunch on Friday" } }

      it "is refused by class, never by value" do
        expect { shape.new.__send__(:result) }.to raise_error(unanswerable) {|error|
          expect(error.message)
            .to start_with("transact :result for TransactShape at :result: answered String, which is not an")
          expect(error.message).not_to include("lunch")
        }
      end

      it "records the handover with no answer, so the effect never runs again" do
        journey = shape.new
        2.times { expect { journey.__send__(:result) }.to raise_error(unanswerable) }
        expect(journey.runs).to eq(1)
        expect(journey.enacted.to_data).to match("result" => String)
      end

      it "says on the next ask that there is no answer to return" do
        journey = shape.new
        expect { journey.__send__(:result) }.to raise_error(unanswerable, /answered String/)
        expect { journey.__send__(:result) }.to raise_error(unanswerable, /no answer recorded/)
      end
    end

    it "refuses an Integer wider than 64 bits" do
      huge = answering(Integer) { 2**64 }.new
      expect { huge.__send__(:result) }.to raise_error(unanswerable, /answered Integer/)
    end

    it "admits the widest 64-bit Integers, and refuses one past either end" do
      [(2**63) - 1, -(2**63)].each do |edge|
        expect(answering(Integer) { edge }.new.__send__(:result)).to eq(edge)
      end
      [2**63, -(2**63) - 1].each do |past|
        expect { answering(Integer) { past }.new.__send__(:result) }.to raise_error(unanswerable)
      end
    end

    it "admits a 32-character tag and refuses a 33-character one" do
      expect(answering(Symbol) { :"a#{'b' * 31}" }.new.__send__(:result)).to eq(:"a#{'b' * 31}")
      expect { answering(Symbol) { :"a#{'b' * 32}" }.new.__send__(:result) }.to raise_error(unanswerable)
    end

    it "refuses a Symbol that is no outcome tag" do
      expect { answering(Symbol) { :"Lunch on Friday" }.new.__send__(:result) }
        .to raise_error(unanswerable, /answered Symbol, which is not a Symbol tag/)
    end

    {
      "a String member" => ->(type) { type.new(launched: 1, skipped: "no", partial: nil) },
      "a Symbol member" => ->(type) { type.new(launched: 1, skipped: :none, partial: nil) },
      "a nested report" => lambda {|type|
        type.new(launched: 1, skipped: 0, partial: type.new(launched: 1, skipped: 0, partial: nil))
      },
      "a sibling Data class" => ->(_type) { Data.define(:launched).new(launched: 1) }
    }.each do |label, build|
      it "refuses a report holding #{label}" do
        type = report
        expect { answering(type) { build.call(type) }.new.__send__(:result) }
          .to raise_error(unanswerable, /which is not a .* of Integers and flags/)
      end
    end

    it "admits a report of Integers, flags and nils" do
      answer = report.new(launched: 3, skipped: 0, partial: nil)
      expect(answering(report) { answer }.new.__send__(:result)).to eq(answer)
    end

    it "carries no answer in anything it notifies" do
      journey = probe.new
      events = events_of(journey)
      2.times { journey.ask(4711) }
      expect(events.map(&:first)).to include(:effect_enacted, :transact_replayed)
      expect(events.map(&:last).inspect).not_to include("4711001")
    end

    it "notifies a replay with its address" do
      journey = probe.new
      events = events_of(journey)
      2.times { journey.ask(3) }
      expect(events).to include([:transact_replayed, { effect: :relaunch_chunk, discriminator: 3 }])
    end
  end

  describe "after a round trip through the row" do
    {
      "an Integer" => [Integer, 4711],
      "a Symbol" => [Symbol, :contended]
    }.each do |label, (type, answer)|
      it "replays #{label} equal to the one first answered" do
        shape = answering(type) { answer }
        first = shape.new
        expect(first.__send__(:result)).to eq(answer)
        stored = JSON.parse(JSON.generate(first.enacted.to_data))
        second = with_ledger(shape.new, stored)
        expect(second.enacted).to eq(first.enacted)
        expect([second.__send__(:result), second.runs]).to eq([answer, nil])
      end
    end

    it "replays a Data report equal to the one first answered" do
      answer = report.new(launched: 3, skipped: 0, partial: true)
      shape = answering(report) { answer }
      first = shape.new
      first.__send__(:result)
      second = with_ledger(shape.new, JSON.parse(JSON.generate(first.enacted.to_data)))
      expect([second.__send__(:result), second.runs]).to eq([answer, nil])
    end

    it "replays each discriminated address after the round trip, and runs a new one" do
      first = probe.new
      first.ask(3)
      second = with_ledger(probe.new, JSON.parse(JSON.generate(first.enacted.to_data)))
      expect([second.ask(3), second.runs]).to eq([3001, nil])
      expect([second.ask(4), second.runs]).to eq([4001, 1])
    end

    it "refuses a recorded report its type no longer admits" do
      journey = with_ledger(answering(report) { nil }.new,
                            "result" => ["2026-10-21T12:00:00Z",
                                         { "launched" => "Lunch", "skipped" => 0, "partial" => nil }])
      expect { journey.__send__(:result) }
        .to raise_error(unanswerable, /its recorded answer is not a .* of Integers and flags/) {|error|
          expect(error).to have_attributes(transact: :result, refusal: :recorded_answer_unreadable)
        }
      expect(journey.runs).to be_nil
    end

    it "refuses a recorded report whose keys are not member names" do
      journey = with_ledger(answering(report) { nil }.new, "result" => ["2026-10-21T12:00:00Z", { 1 => 2 }])
      expect { journey.__send__(:result) }.to raise_error(unanswerable, /its recorded answer is not a/)
    end

    it "refuses a recorded answer its type cannot decode" do
      shape = answering(report) { nil }
      journey = with_ledger(shape.new, "result" => ["2026-10-21T12:00:00Z", { "unknown" => 1 }])
      expect { journey.__send__(:result) }.to raise_error(unanswerable, /its recorded answer is not a/)
    end

    it "snags on an entry handed over before the name was a transact, rather than handing it over again" do
      journey = with_ledger(answering(Integer) { 1 }.new, "result" => "2026-10-21T12:00:00Z")
      expect { journey.__send__(:result) }
        .to raise_error(unanswerable, /at :result: handed over with no answer recorded/) {|error|
          expect(error).to have_attributes(transact: :result, refusal: :no_answer_recorded)
        }
      expect(journey.runs).to be_nil
    end
  end

  describe "reading its recorded answers" do
    let(:counts) { Data.define(:written, :moved) }

    let(:sweep) do
      type = counts
      Class.new(base) do
        def sweep(batch) = confirm_batch(batch:)

        docket unique_by: :batch, as: type
        transact def confirm_batch!(batch:) = self.class.answered.fetch(batch)

        enact def store! = nil

        def self.answered = @answered ||= {}
      end
    end

    it "answers every address's recorded answer, decoded by its as:" do
      sweep.answered.merge!("a" => counts.new(written: 2, moved: 1), "b" => counts.new(written: 0, moved: 3))
      journey = sweep.new
      journey.sweep("a")
      journey.sweep("b")
      expect(journey.transact_answers(:confirm_batch))
        .to contain_exactly(counts.new(written: 2, moved: 1), counts.new(written: 0, moved: 3))
      expect(journey.transact_answers(:confirm_batch).sum(&:moved)).to eq(4)
    end

    it "answers nothing for a transact not yet asked" do
      expect(sweep.new.transact_answers(:confirm_batch)).to eq([])
    end

    it "answers a name-level answer" do
      journey = answering(Integer) { 7 }.new
      journey.__send__(:result)
      expect(journey.transact_answers(:result)).to eq([7])
    end

    it "skips an entry handed over with no answer recorded" do
      entries = { "a" => "2026-10-21T12:00:00Z",
                  "b" => ["2026-10-21T12:00:00Z", { "written" => 1, "moved" => 0 }] }
      journey = with_ledger(sweep.new, "confirm_batch" => entries)
      expect(journey.transact_answers(:confirm_batch)).to eq([counts.new(written: 1, moved: 0)])
    end

    it "refuses a name no transact declares" do
      expect { sweep.new.transact_answers(:nowhere) }
        .to raise_error(transact_error, /no transact declares :nowhere/)
    end

    it "refuses an enactment's name" do
      expect {
        sweep.new.transact_answers(:store)
      }.to raise_error(transact_error, /no transact declares :store/)
    end

    it "refuses a recorded answer that no longer reads back as its type" do
      entries = { "a" => ["2026-10-21T12:00:00Z", { "written" => "Lunch", "moved" => 0 }] }
      journey = with_ledger(sweep.new, "confirm_batch" => entries)
      expect { journey.transact_answers(:confirm_batch) }
        .to raise_error(unanswerable, /a recorded answer is not a .* of Integers and flags/) {|error|
          expect(error).to have_attributes(transact: :confirm_batch, refusal: :recorded_answer_unreadable)
        }
    end

    it "reads only its own run's ledger, never a predecessor's" do
      predecessor = probe.new
      predecessor.ask(3)
      successor = probe.new
      successor.journey_succession.took_over_from(predecessor)
      expect(successor.transact_answers(:relaunch_chunk)).to eq([])
    end
  end

  describe "one word per name at the call" do
    it "refuses to enact a transact" do
      expect { probe.new.enact(:relaunch_chunk, chunk: 3) }
        .to raise_error(transact_error, /:relaunch_chunk is a transact, whose answer is read/)
    end

    it "refuses to transact an enactment" do
      shape = Class.new(base) { enact def store! = nil }
      expect { shape.new.transact(:store) }.to raise_error(transact_error, /no transact declares :store/)
    end

    it "refuses to transact an undeclared name" do
      expect { base.new.transact(:nowhere) }.to raise_error(transact_error, /no transact declares :nowhere/)
    end
  end

  describe "across a succession" do
    it "replays only its own run's answers, while enacted? still walks the chain" do
      predecessor = probe.new
      predecessor.ask(3)
      successor = probe.new
      successor.journey_succession.took_over_from(predecessor)

      expect(successor.enacted?(:relaunch_chunk, chunk: 3)).to be(true)
      2.times { successor.ask(3) }
      expect(successor.runs).to eq(1)
    end
  end
end
# rubocop:enable RSpec/DescribeClass
