# frozen_string_literal: true

require "spec_helper"

# ADR-0041: an action writes no journey state, and what the cop cannot see
# behind a helper, this sees at run time.
RSpec.describe Journeys::Journey::Diagnostics::EffectWroteStateListener do
  let(:complaint) { Journeys::Journey::Diagnostics::Complaint }
  let(:listener) { described_class.new(mode: :raise) }

  let(:journey_class) do
    Class.new do
      include Journeys::Journey
      def self.name = "TallyingProbe"

      snapshot :refused

      def initialize = @refused = 0

      stage def confirm = confirm_items(items: [1, 2])

      # One clean line to the cop; the write hides in the helper.
      enact def confirm_items!(items:) = transition_items(items)

      def transition_items(items) = @refused += items.size
    end
  end

  let(:clean_class) do
    Class.new do
      include Journeys::Journey
      def self.name = "CleanProbe"

      def self.handed = @handed ||= []

      stage def confirm = confirm_items(items: [1, 2])

      enact def confirm_items!(items:) = self.class.handed << items
    end
  end

  let(:transact_class) do
    Class.new do
      include Journeys::Journey
      def self.name = "LaunchingProbe"

      attr_reader :answer

      stage def relaunch = @answer = relaunch_chunk(chunk: 3)

      docket unique_by: :chunk, as: Integer
      transact def relaunch_chunk!(chunk:) = (@launched = chunk * 10)
    end
  end

  def outfit(*listeners, **kit) = Journeys::Journey::Outfit.null.with(listeners:, **kit)

  def watched(journey, listener) = journey.traverse(outfit: outfit(listener))

  it "complains about a state write hidden behind a helper, after the ledger records the handover" do
    journey = journey_class.new

    expect { watched(journey, listener) }.to raise_error(
      complaint,
      "effect_wrote_state: TallyingProbe's confirm_items wrote refused — " \
      "a result the journey reads is a need, or a transact if repeating the effect would be harmful"
    )
    expect(journey).to be_enacted(:confirm_items)
  end

  it "reports rather than raises in warn mode" do
    complaints = []
    Journeys::Journey::Diagnostics.reporting_to(complaints.method(:<<)) do
      watched(journey_class.new, described_class.new(mode: :warn))
    end

    expect(complaints.map(&:message)).to contain_exactly(/TallyingProbe's confirm_items wrote refused/)
    expect(complaints.sole.key.to_h).to include(diagnostic: :effect_wrote_state, journey: "TallyingProbe",
                                                subject: :confirm_items)
  end

  it "says nothing about an action that only hands over" do
    expect { watched(clean_class.new, listener) }.not_to raise_error
  end

  it "complains about a transact's action that writes state" do
    expect { watched(transact_class.new, listener) }
      .to raise_error(complaint, /LaunchingProbe's relaunch_chunk wrote launched/)
  end

  it "says nothing about an action the enactor intercepted" do
    intercepting = outfit(listener, enactor: Journeys::Journey::PassthroughEnactor.new)

    expect { journey_class.new.traverse(outfit: intercepting) }.not_to raise_error
  end

  it "complains about an action the enactor passed through" do
    passing = outfit(listener,
                     enactor: Journeys::Journey::PassthroughEnactor.new(passthrough: [:confirm_items]))

    expect { journey_class.new.traverse(outfit: passing) }.to raise_error(complaint, /wrote refused/)
  end

  it "watches from a journey's own listeners and from one drive's" do
    own = journey_class.new.tap { _1.journey_listeners << listener }

    expect { own.traverse }.to raise_error(complaint, /wrote refused/)
    expect { journey_class.new.traverse(listeners: [listener]) }.to raise_error(complaint, /wrote refused/)
  end

  it "speaks only to a handover" do
    expect { listener.call(:stage_committed, journey_class.new, effect: :confirm_items, touched: [:refused]) }
      .not_to raise_error
  end

  it "says nothing of a handover nobody watched" do
    expect { listener.call(:effect_enacted, journey_class.new, effect: :confirm_items) }.not_to raise_error
  end

  it "says nothing of a watched handover that touched nothing" do
    expect { listener.call(:effect_enacted, journey_class.new, effect: :confirm_items, touched: []) }
      .not_to raise_error
  end

  it "complains about a handover it could not watch, naming what stopped it by class" do
    expect {
      listener.call(:effect_enacted, journey_class.new, effect: :confirm_items,
touched: [], unpictured: "ArgumentError")
    }.to raise_error(complaint,
                     "effect_wrote_state: TallyingProbe's confirm_items could not be watched (ArgumentError)")
  end

  describe "a transact that complains under strict" do
    let(:replaying_class) do
      Class.new do
        include Journeys::Journey
        def self.name = "ReplayingProbe"

        def self.launches = @launches ||= []

        attr_reader :answers

        stage def relaunch = @answers = [relaunch_chunk(chunk: 3)]
        stage def relaunch_again = @answers << relaunch_chunk(chunk: 3)

        docket unique_by: :chunk, as: Integer
        transact def relaunch_chunk!(chunk:) = (self.class.launches << chunk) && (@launched = chunk * 10)
      end
    end

    it "has recorded its answer first, so the next ask replays it rather than repeating the effect" do
      journey = replaying_class.new
      expect { watched(journey, listener) }.to raise_error(complaint, /relaunch_chunk wrote launched/)

      journey.traverse(outfit: outfit)

      expect([journey.answers, replaying_class.launches]).to eq([[30, 30], [3]])
    end
  end

  it "records the handover of an action it could not picture afterwards" do
    journey = journey_class.new
    pictures = 0
    allow(journey.journey_snapshotter).to receive(:captured_members).and_wrap_original {|original|
      (pictures += 1) == 2 ? raise(ArgumentError) : original.call
    }

    expect { watched(journey, listener) }.to raise_error(complaint, /could not be watched \(ArgumentError\)/)
    expect([journey.enacted?(:confirm_items), pictures]).to eq([true, 2])
  end

  describe "a held site" do
    let(:holding) do
      Class.new(described_class) do
        def held_writes = { "TallyingProbe" => { confirm_items: %i[refused] } }
      end
    end

    it "holds nothing for another journey's effect of the same name" do
      other = Class.new(journey_class) { def self.name = "OtherProbe" }

      expect {
        holding.new(mode: :raise).call(:effect_enacted, other.new,
                                       effect: :confirm_items, touched: %i[refused])
      }
        .to raise_error(complaint, /OtherProbe's confirm_items wrote refused/)
    end

    it "holds nothing for another effect of the same journey" do
      expect {
        holding.new(mode: :raise).call(:effect_enacted, journey_class.new,
                                       effect: :dismiss_items, touched: %i[refused])
      }.to raise_error(complaint, /dismiss_items wrote refused/)
    end

    it "is let write the names it holds" do
      expect {
        holding.new(mode: :raise).call(:effect_enacted, journey_class.new,
                                       effect: :confirm_items, touched: %i[refused])
      }
        .not_to raise_error
    end

    it "is still reported for a name it does not hold, naming only that one" do
      expect {
        holding.new(mode: :raise).call(:effect_enacted, journey_class.new,
                                       effect: :confirm_items, touched: %i[refused tally])
      }
        .to raise_error(complaint, /confirm_items wrote tally —/)
    end
  end

  describe "a handover nobody watches" do
    let(:events) { [] }
    let(:recorder) { ->(event, _journey, **payload) { events << payload if event == :effect_enacted } }

    it "hands its enactor the action itself, and says nothing of what it touched" do
      actions = []
      enactor = ->(_name, args, kwargs, action) { actions << action && action.call(*args, **kwargs) }
      journey = clean_class.new

      journey.traverse(outfit: outfit(recorder, enactor:))

      expect([actions.sole, events.sole.key?(:touched)]).to eq([journey.method(:confirm_items!), false])
    end

    it "says what it touched once watched, even when that is nothing" do
      clean_class.new.traverse(outfit: outfit(recorder, listener))

      expect(events.sole[:touched]).to eq([])
    end

    it "is not watched by a listener that answers watches_actions? falsely" do
      declining = Class.new { def watches_actions? = false; def call(*, **) = nil }.new
      clean_class.new.traverse(outfit: outfit(recorder, declining))

      expect(events.sole.key?(:touched)).to be(false)
    end
  end
end
