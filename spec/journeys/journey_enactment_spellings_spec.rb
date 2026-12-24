# frozen_string_literal: true

require "spec_helper"

# The words an `enact` or `transact` declaration is written in: its keyword
# inputs are `given:`, or `from:`, and a transact's answer is `as:`, or `to:`.
# Whichever was written is the word a refusal uses.
# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journey enactment spellings" do
  let(:stage_error) { Journeys::Journey::StageError }

  def journey_class(&body)
    Class.new do
      include Journeys::Journey
      def self.name = "SpellingProbe"
      class_eval(&body)
    end
  end

  def declared(klass, name) = klass.journey_enactments.fetch(name)

  describe "an enact's inputs" do
    %i[given from].each do |spelling|
      it "are annotated with #{spelling}: and checked where the effect fires" do
        stored = []
        klass = journey_class { enact(:store, spelling => { count: Integer }) {|count:| stored << count } }
        journey = klass.new

        expect { journey.__send__(:store, count: "three") }
          .to raise_error(stage_error,
                          /\Aenact :store for .*: payload :count is String, which Integer does not admit\z/)
        expect(stored).to be_empty
        journey.__send__(:store, count: 3)
        expect(stored).to eq([3])
      end
    end

    it "resolve each annotation through Archetype.for, so `[Klass]` reads as an array of Klass" do
      klass = journey_class { enact(:store, given: { counts: [Integer] }) {|counts:| counts } }

      expect { klass.new.__send__(:store, counts: [1, :two]) }.to raise_error(stage_error, /:counts/)
      expect { klass.new.__send__(:store, counts: [1, 2]) }.not_to raise_error
    end

    it "refuses given: and from: together, naming both" do
      expect { journey_class { enact(:store, given: { a: Integer }, from: { a: Integer }) {|a:| a } } }
        .to raise_error(ArgumentError,
                        "enact :store: given: and from: are two spellings of one option; write one")
    end

    it "refuses from: docketed beside given: written inline, as one declaration's" do
      expect {
        journey_class {
          docket from: { a: Integer }
          enact(:store, given: { a: Integer }) {|a:| a }
        }
      }.to raise_error(ArgumentError, /given: and from: are two spellings of one option/)
    end

    it "names from: when a from: key names no keyword parameter, at class load" do
      expect { journey_class { enact(:store, from: { itmes: Array }) {|items:| items } } }
        .to raise_error(ArgumentError, "enact :store: from: key(s) [:itmes] name no keyword parameter " \
                                       "of the action (it takes [:items])")
    end

    it "names given: for inputs an earlier declaration supplied" do
      expect {
        journey_class {
          enact(:store, given: { items: Array }) {|items:| items }
          enact(:store) {|records:| records }
        }
      }.to raise_error(ArgumentError, /\Aenact :store: given: key\(s\) \[:items\] name no keyword/)
    end

    it "keeps an earlier declaration's inputs through a bare re-declaration" do
      klass = journey_class {
        enact(:store, given: { count: Integer }) {|count:| count }
        enact :store, guaranteed: true
      }

      expect(declared(klass, :store)).to have_attributes(given: { count: Integer }, guaranteed: true)
      expect { klass.new.__send__(:store, count: "three") }.to raise_error(stage_error, /:count/)
    end

    it "takes any key when the action takes **keyword inputs, and checks it at the handover" do
      klass = journey_class { enact(:store, given: { anything: String }) {|**inputs| inputs } }

      expect {
        klass.new.__send__(:store, anything: 3)
      }.to raise_error(stage_error, /payload :anything is Integer/)
      expect { klass.new.__send__(:store, anything: "3") }.not_to raise_error
    end

    it "are read off options as readily as off a docket" do
      klass = journey_class {
        options from: { count: Integer }
        enact def store!(count:) = count
      }

      expect(declared(klass, :store).given).to eq(count: Integer)
    end
  end

  describe "an answer on an enact" do
    %i[as to].each do |spelling|
      it "is refused inline, naming #{spelling}: and pointing at given:" do
        expect { journey_class { enact(:store, spelling => Integer) { 1 } } }
          .to raise_error(ArgumentError) {|error|
            expect(error.message).to eq(
              "enact :store: #{spelling}: names a transact's answer, and an enact has none; declare its " \
              "keyword inputs with given:, or declare a transact to read an answer"
            )
          }
      end

      it "is refused from a docket, naming #{spelling}:" do
        expect {
          journey_class {
            docket spelling => { item: Integer }
            enact def store!(item:) = item
          }
        }.to raise_error(ArgumentError, /\Aenact :store: #{spelling}: names a transact's answer/)
      end
    end

    it "refuses a doubled spelling before an unknown option" do
      doubled = { given: { a: Integer }, from: { a: Integer }, within: 3 }

      expect { journey_class { enact(:store, **doubled) {|a:| a } } }
        .to raise_error(ArgumentError, /\Aenact :store: given: and from: are two spellings/)
    end

    it "is refused before an unknown option or a doubled spelling is" do
      expect { journey_class { enact(:store, as: Integer, to: Integer, within: 3) { 1 } } }
        .to raise_error(ArgumentError, /\Aenact :store: as: names a transact's answer/)
    end

    it "lists only an enact's own options as known" do
      expect { journey_class { enact(:store, within: 3) { 1 } } }
        .to raise_error(ArgumentError, "enact :store: unknown option(s) [:within]; known options are " \
                                       "[:unique_by, :guaranteed, :payload, :given, :from]")
    end
  end

  describe "a transact's answer" do
    %i[as to].each do |spelling|
      it "is named with #{spelling}:" do
        klass = journey_class { transact(:tally, spelling => Integer) { 1 } }

        expect(klass.new.__send__(:tally)).to eq(1)
        expect(declared(klass, :tally)).to be_transact
      end

      it "is refused as no answer type, naming #{spelling}:" do
        expect { journey_class { transact(:tally, spelling => String) { "1" } } }
          .to raise_error(ArgumentError, /\Atransact :tally: #{spelling}: String is no answer type\./)
      end
    end

    it "refuses as: and to: together, naming both" do
      expect { journey_class { transact(:tally, as: Integer, to: Integer) { 1 } } }
        .to raise_error(ArgumentError,
                        "transact :tally: as: and to: are two spellings of one option; write one")
    end

    it "refuses to: docketed beside as: written inline" do
      expect {
        journey_class {
          docket to: Integer
          transact(:tally, as: Integer) { 1 }
        }
      }.to raise_error(ArgumentError, /as: and to: are two spellings of one option/)
    end

    it "lists a transact's answer spellings among its known options" do
      expect { journey_class { transact(:tally, to: Integer, within: 3) { 1 } } }
        .to raise_error(ArgumentError, "transact :tally: unknown option(s) [:within]; known options are " \
                                       "[:unique_by, :guaranteed, :payload, :given, :from, :as, :to]")
    end
  end

  describe "a transact's inputs" do
    it "are declared beside its answer, in either spelling of each" do
      klass = journey_class {
        docket from: { items: Archetype([Integer]) }, to: Integer
        transact def tally!(items:) = items.sum

        transact(:count, given: { items: Array }, as: Integer) {|items:| items.size }
      }

      journey = klass.new
      expect { journey.__send__(:tally, items: [1, :two]) }.to raise_error(stage_error, /payload :items/)
      expect { journey.__send__(:count, items: "1, 2") }.to raise_error(stage_error, /payload :items/)
      expect([journey.__send__(:tally, items: [1, 2]), journey.__send__(:count, items: [1, 2])]).to eq([3, 2])
    end

    it "are judged against the action's keyword parameters at class load" do
      expect {
        journey_class {
          transact(:tally, from: { itmes: Array }, to: Integer) {|items:|
            items.size
          }
        }
      }
        .to raise_error(ArgumentError, /\Atransact :tally: from: key\(s\) \[:itmes\] name no keyword/)
    end

    it "refuses a non-Hash annotation, naming the spelling written" do
      expect { journey_class { transact(:tally, from: [Integer], to: Integer) {|items:| items.size } } }
        .to raise_error(ArgumentError,
                        /\Atransact :tally: from: annotates keyword inputs, so it takes a Hash/)
    end
  end
end
# rubocop:enable RSpec/DescribeClass
