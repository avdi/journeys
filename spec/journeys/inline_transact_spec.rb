# frozen_string_literal: true

RSpec.describe "an inline transact" do
  let(:journey_class) do
    Class.new do
      include Journeys::Journey

      attr_reader :answers, :charges

      def initialize(answer_type: Symbol)
        @answer_type = answer_type
        @answers = []
        @charges = 0
      end

      stage def charge
        2.times do
          @answers << transact(:charge_card, as: @answer_type, amount: 5) do |amount:|
            @charges += amount
            :charged
          end
        end
      end

      enact def send_note! = nil

      stage def misuse_enact
        transact(:send_note, as: Symbol) { :sent }
      end

      def self.name = "InlineCharge"
    end
  end

  it "hands the effect over once and answers every ask with the recorded receipt" do
    run = journey_class.new.traverse(through: :charge)

    expect(run.answers).to eq(%i[charged charged])
    expect(run.charges).to eq(5)
    expect(run.enacted?(:charge_card)).to be(true)
  end

  it "refuses an answer type no receipt may have, as misuse" do
    expect { journey_class.new(answer_type: String).traverse(through: :charge) }
      .to raise_error(Journeys::Journey::StageError, /charge_card/)
  end

  it "does not turn a declared enactment into a transact" do
    expect { journey_class.new.traverse }
      .to raise_error(Journeys::Journey::StageError, /no transact declares :send_note/)
  end

  it "is refused without a block" do
    klass = Class.new do
      include Journeys::Journey

      stage def charge = transact(:charge_card, as: Symbol)
    end

    expect { klass.new.traverse }.to raise_error(Journeys::Journey::StageError, /no transact declares/)
  end

  it "is refused under a charter that does not declare it" do
    journey_class.charter :enactments

    expect { journey_class.new.traverse(through: :charge) }
      .to raise_error(Journeys::Journey::UndeclaredEnactment)
  end
end
