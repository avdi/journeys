# frozen_string_literal: true

require "spec_helper"

# `docket` (ADR-0007, ADR-0006): a one-shot annotation consumed by the next
# declaration, plus a scoped block form for properties several declarations
# share.
# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journey.docket" do
  def journey_class(&body)
    Class.new do
      include Journeys::Journey
      def self.name = "DocketProbe"
      class_eval(&body) if body
    end
  end

  describe "the queued form" do
    it "annotates the declaration that follows it" do
      klass = journey_class {
        docket guaranteed: true
        enact def deliver! = :done
      }
      expect(klass.journey_enactments.fetch(:deliver).guaranteed).to be(true)
    end

    it "is consumed, so the declaration after that carries nothing" do
      klass = journey_class {
        docket guaranteed: true
        enact def deliver!  = :done
        enact def dismiss_item! = :done
      }
      expect(klass.journey_enactments.fetch(:dismiss_item).guaranteed).to be_nil
    end

    it "loses to an inline option on the same declaration" do
      klass = journey_class {
        docket unique_by: :from_docket
        enact(def deliver! = :done, unique_by: :from_the_line)
      }
      expect(klass.journey_enactments.fetch(:deliver).unique_by).to eq(:from_the_line)
    end

    it "reaches a need's own options" do
      klass = journey_class {
        docket as: Time
        need(:clock) { Time.current }
      }
      expect(klass.journey_needs.fetch(:clock).as).to eq(Time)
    end

    it "supplies per-member defaults for snapshot, which per-member options beat" do
      klass = journey_class {
        docket persist: false
        snapshot :eml, prompt_messages: { persist: true }
      }
      expect(klass.journey_snapshot_members.fetch(:eml).persist).to be(false)
      expect(klass.journey_snapshot_members.fetch(:prompt_messages).persist).to be(true)
    end

    it "refuses a queued option no snapshot member reads, where it was written" do
      expect {
        journey_class {
          docket matching: Object
          snapshot :eml
        }
      }
        .to raise_error(ArgumentError, /snapshot :eml: unknown option\(s\) \[:matching\]/)
    end

    it "applies a scoped member option to the snapshot inside the scope" do
      klass = journey_class {
        docket(persist: false) { snapshot :eml }
      }
      expect(klass.journey_snapshot_members.fetch(:eml)).not_to be_persist
    end

    it "applies to every name a multi-name declaration declares" do
      klass = journey_class {
        docket persist: false
        snapshot :eml, :prompt_messages
      }
      expect(klass.journey_snapshot_members.fetch(:prompt_messages).persist).to be(false)
    end
  end

  describe "what it refuses" do
    it "raises on a second docket with no declaration between them" do
      expect {
        journey_class {
          docket guaranteed: true
          docket unique_by: :item_id
        }
      }.to raise_error(ArgumentError, /unconsumed docket/)
    end

    it "raises at the first drive when a docket annotated nothing at all" do
      klass = journey_class {
        stage def only = nil
        docket guaranteed: true
      }
      expect { klass.new.traverse }
        .to raise_error(Journeys::Journey::StageError, /leftover docket/)
    end

    it "raises when queued before a macro that carries no options, naming the fix" do
      expect {
        journey_class {
          docket payload: -> { {} }
          enact stage def sweep! = :done
        }
      }.to raise_error(ArgumentError, /declare the mediating macro innermost/)
    end

    it "rejects an option no declaration knows" do
      expect {
        journey_class {
          docket nonsense: true
          enact def deliver! = :done
        }
      }.to raise_error(ArgumentError, /unknown option/)
    end
  end

  describe "the scoped form" do
    it "annotates every declaration inside the block" do
      klass = journey_class {
        docket guaranteed: true do
          enact def confirm_items!(items:) = items
          enact def dismiss_items!(items:)    = items
        end
      }
      expect(klass.journey_enactments.fetch(:confirm_items).guaranteed).to be(true)
      expect(klass.journey_enactments.fetch(:dismiss_items).guaranteed).to be(true)
    end

    it "leaves no state behind for declarations after the block" do
      klass = journey_class {
        docket guaranteed: true do
          enact def confirm_items!(items:) = items
        end
        enact def dismiss_items!(items:) = items
      }
      expect(klass.journey_enactments.fetch(:dismiss_items).guaranteed).to be_nil
    end

    it "passes through a macro that carries no options, unlike the queued form" do
      klass = journey_class {
        docket guaranteed: true do
          stage enact def sweep! = :done
        end
      }
      expect(klass.journey_itinerary_stages).to eq([:sweep])
      expect(klass.journey_enactments.fetch(:sweep).guaranteed).to be(true)
    end

    it "loses to a queued docket on the declaration itself" do
      klass = journey_class {
        docket guaranteed: true do
          docket guaranteed: false
          enact def confirm_items!(items:) = items
        end
      }
      expect(klass.journey_enactments.fetch(:confirm_items).guaranteed).to be(false)
    end
  end

  describe "`options`, the plainer spelling" do
    it "annotates the next declaration exactly as docket does" do
      klass = journey_class {
        options guaranteed: true
        enact def confirm_items!(items:) = items
      }
      expect(klass.journey_enactments.fetch(:confirm_items).guaranteed).to be(true)
    end

    it "takes the scoped block form too" do
      klass = journey_class {
        options guaranteed: true do
          enact def confirm_items!(items:) = items
        end
      }
      expect(klass.journey_enactments.fetch(:confirm_items).guaranteed).to be(true)
    end

    it "names itself, not `docket`, when the paperwork reaches no declaration" do
      klass = journey_class {
        options guaranteed: true
      }
      expect { klass.new.traverse }
        .to raise_error(Journeys::Journey::StageError, /leftover options/)
    end

    it "names itself when queued before a macro that carries no options" do
      expect {
        journey_class {
          options guaranteed: true
          stage def sweep = :done
        }
      }.to raise_error(ArgumentError, /\Aoptions \[:guaranteed\] was queued/)
    end

    it "names both spellings when one follows the other unconsumed" do
      expect {
        journey_class {
          docket guaranteed: true
          options unique_by: :item_id
        }
      }.to raise_error(ArgumentError, /options \[:unique_by\] follows an unconsumed docket/)
    end
  end

  describe "payload: — where a stage-composed enactment's payload comes from" do
    let(:klass) do
      Class.new do
        include Journeys::Journey
        def self.name = "StagePayloadProbe"

        attr_reader :abandoned

        def initialize(account_id:) = @account_id = account_id

        docket payload: -> { { account_id: @account_id } }
        stage enact def abandon_runs!(account_id:) = @abandoned = account_id
      end
    end

    it "derives the payload from the journey" do
      journey = klass.new(account_id: "someone").traverse!
      expect(journey.abandoned).to eq("someone")
    end

    it "puts that payload on the manifest, so an assertion can read the scope" do
      manifest = []
      journey = klass.new(account_id: "someone")
      journey.journey_enactor = ->(name, _args, kwargs, _action) { manifest << [name, kwargs] }
      journey.traverse!
      expect(manifest).to eq([[:abandon_runs, { account_id: "someone" }]])
    end

    it "never second-guesses a payload the call site supplied" do
      journey = klass.new(account_id: "someone")
      journey.__send__(:abandon_runs, account_id: "explicit")
      expect(journey.abandoned).to eq("explicit")
    end
  end
end
# rubocop:enable RSpec/DescribeClass
