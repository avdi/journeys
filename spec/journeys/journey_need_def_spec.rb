# frozen_string_literal: true

require "spec_helper"

# `need def name! = default` (ADR-0007): the def is the need's default, the
# bang is stripped from its key, and the macro adds the mediated bangless
# reader the bang makes room for.
# rubocop:disable RSpec/DescribeClass
RSpec.describe "Journey.need def" do
  let(:stage_error) { Journeys::Journey::StageError }

  def declaring(&)
    Class.new {
      include Journeys::Journey; def self.name = "NeedDefProbe"; class_eval(&)
    }
  end

  describe "the endless and the multi-line spellings" do
    let(:klass) do
      declaring do
        need def clock! = :real_clock

        need def label!
          prefix = "n"
          "#{prefix}-label"
        end
        def read_clock = clock
      end
    end

    it "keys the need on the bare name, with no block of its own" do
      expect(klass.journey_needs.keys).to eq(%i[clock label])
      expect(klass.journey_needs.fetch(:clock).block).to be_nil
    end

    it "generates the mediated private reader, leaving the raw def callable" do
      journey = klass.new

      expect(journey.read_clock).to eq(:real_clock)
      expect(klass.private_method_defined?(:clock)).to be(true)
      expect(journey.__send__(:clock!)).to eq(:real_clock)
    end

    it "answers a multi-line def as the default" do
      expect(klass.new.journey_default_for(:label)).to eq("n-label")
    end

    it "lets a provide override the def, which the mediated reader consults" do
      outfit_with(provisioner: { clock: :fake_clock })

      expect(klass.new.read_clock).to eq(:fake_clock)
    end

    it "fires need_resolved through the raw rung" do
      seen = []
      journey = klass.new
      journey.journey_listeners << ->(event, _journey, **facts) {
        seen << facts[:via] if event == :need_resolved
      }
      journey.read_clock

      expect(seen).to eq([:raw])
    end
  end

  describe "options" do
    it "carries as: and fresh: from the def line" do
      klass = declaring {
        need def roll!(id) = id, as: Integer, fresh: true
      }

      expect(klass.journey_needs.fetch(:roll)).to have_attributes(as: Integer, fresh: true)
    end

    it "takes options from a docket" do
      klass = declaring {
        docket as: Symbol
        need def kind! = :k
      }

      expect(klass.journey_needs.fetch(:kind).as).to eq(Symbol)
    end

    it "answers a fresh def, handing it the minted instance on every ask" do
      journey = declaring { need def roll!(id) = "r#{id}", fresh: true }.new

      rolls = [journey.need_fresh(:roll), journey.need_fresh(:roll)]

      expect(rolls).to all(start_with("r"))
      expect(rolls.uniq.size).to eq(2)
    end

    it "refuses default_of: beside a def, which is already the default" do
      expect { declaring { need def clock! = 1, default_of: :other } }
        .to raise_error(ArgumentError, /the def is the default/)
    end

    it "names a def as a default_of: source it cannot share, since it holds no block" do
      klass = declaring {
        need def clock! = :real
        need :alarm, default_of: :clock
      }

      expect { klass.new.need(:alarm) }.to raise_error(stage_error, /:clock has no default block to share/)
    end
  end

  describe "a def that takes the instance, as a block does" do
    let(:argument_error) { ArgumentError }

    {
      "a required parameter" => ->(klass, **opts) {
        klass.need(klass.class_exec {
          def x!(id) = id
        }, **opts)
      },
      "an optional parameter" => ->(klass, **opts) {
        klass.need(klass.class_exec {
          def x!(id = nil) = id
        }, **opts)
      },
      "a splat" => ->(klass, **opts) { klass.need(klass.class_exec { def x!(*ids) = ids }, **opts) }
    }.each do |shape, declare|
      it "allows #{shape}, fresh or not" do
        expect { declare.call(declaring { nil }) }.not_to raise_error
        expect { declare.call(declaring { nil }, fresh: true) }.not_to raise_error
      end
    end

    it "allows a keyword parameter, which is no instance" do
      expect { declaring { need def x!(scale: 1) = scale } }.not_to raise_error
    end

    it "hands a need's def the instance" do
      journey = declaring {
        need def seat!(id) = "seat-#{id}"
      }.new

      expect(journey.need(:seat, 7)).to eq("seat-7")
    end
  end

  describe "the ivar spelling" do
    it "reads the docket's ivar: true, the documented spelling" do
      klass = declaring {
        docket ivar: true
        need def eml! = :source
        def read = @eml
      }
      journey = klass.new
      journey.need(:@eml)

      expect(journey.read).to eq(:source)
      expect(klass.private_method_defined?(:eml)).to be(false)
    end

    it "holds the answer in the ivar a Symbol names" do
      klass = declaring {
        docket ivar: :@source_eml
        need def eml! = :source
        def read = @source_eml
      }
      journey = klass.new
      journey.need(:@eml)

      expect(journey.read).to eq(:source)
      expect(klass.journey_needs.fetch(:eml).ivar_name).to eq(:@source_eml)
    end

    it "reads :@source_eml and :source_eml as one ivar, from a docket or inline" do
      spellings = [
        declaring { docket(ivar: :@source_eml); need(def eml! = 1) },
        declaring { docket(ivar: :source_eml); need(def eml! = 1) },
        declaring { need def eml! = 1, ivar: :@source_eml },
        declaring { need def eml! = 1, ivar: :source_eml }
      ]

      expect(spellings.map {|klass| klass.journey_needs.fetch(:eml).ivar_name }.uniq).to eq([:@source_eml])
    end

    it "refuses a Symbol that is no ivar name once normalized, naming it" do
      expect { declaring { need def eml! = 1, ivar: :@@x } }
        .to raise_error(ArgumentError, /ivar: takes true, false or the name of an ivar \(got :@x\)/)
    end

    it "holds a provision's answer in the named ivar" do
      outfit_with(provisioner: { eml: :provided })
      klass = declaring {
        docket ivar: :source_eml
        need def eml! = :source
        def read = @source_eml
      }
      journey = klass.new
      journey.need(:@eml)

      expect(journey.read).to eq(:provided)
    end

    it "refuses an ivar: that names no ivar" do
      expect { declaring { need def eml! = 1, ivar: "no spaces" } }
        .to raise_error(ArgumentError, /ivar: takes true, false or the name/)
    end

    it "assigns the ivar and defines no reader, as need :@name does" do
      klass = declaring {
        need def eml! = :source, ivar: true
        def read = @eml
      }
      journey = klass.new
      journey.need(:@eml)

      expect(journey.read).to eq(:source)
      expect(klass.journey_needs.fetch(:eml).ivar).to be(true)
      expect(klass.private_method_defined?(:eml)).to be(false)
    end

    it "refuses a non-boolean, non-Symbol ivar:" do
      expect { declaring { need def eml! = 1, ivar: 1 } }
        .to raise_error(ArgumentError, /ivar: takes true, false or the name/)
    end
  end

  describe "on the test bench" do
    subject(:bench) { Journeys::Journey::TestBench.new(registry: Journeys::Journey::TestBench::Registry.new) }

    let(:klass) do
      declaring do
        need def clock! = :real_clock
        stage def tell = @told = clock
        attr_reader :told
      end
    end

    it "answers a provision ahead of the def, as it does a block" do
      scout = bench.retrace(klass, subject: -> { klass.new }, provisions: { clock: :fake_clock })

      expect(scout.journey.told).to eq(:fake_clock)
      expect(scout.journal.needed(:clock).rung).to eq(:provided)
    end

    it "stands in for the def, as for a block, unless it is passed through" do
      block_class = declaring {
        need(:clock) { :real_clock }
        stage def tell = @told = clock
        attr_reader :told
      }
      def_scout = bench.retrace(klass, subject: -> { klass.new }, passthrough: [:clock])
      block_scout = bench.retrace(block_class, subject: -> { block_class.new }, passthrough: [:clock])
      stood_in = bench.retrace(klass, subject: -> { klass.new })

      expect(def_scout.journey.told).to eq(:real_clock)
      expect(stood_in.journey.told).not_to eq(:real_clock)
      expect(def_scout.journal.needed(:clock).rung).to eq(block_scout.journal.needed(:clock).rung)
    end
  end

  describe "refusals" do
    it "refuses a hand-written method on the name the macro adds, naming it" do
      expect {
        declaring do
          def clock = :mine
          need def clock! = :raw
        end
      }.to raise_error(stage_error,
                       /clock already defined.*need refuses to clobber it — the default form is clock!/)
    end

    it "refuses a bangless def, which collides with the reader the macro adds" do
      expect { declaring { need def clock = Time } }
        .to raise_error(stage_error, /clock already defined.*default form is clock!/)
    end

    it "records nothing when the reader would clobber" do
      klass = declaring { def clock = :mine }

      expect { klass.need def clock! = :raw }.to raise_error(stage_error)
    end

    it "refuses a bang name whose def was never written" do
      expect { declaring { need :clock! } }
        .to raise_error(stage_error, /need :clock .*no clock! — write the default above/)
    end

    it "refuses a block beside a def" do
      expect { declaring { def clock! = 1; need(:clock!) { 2 } } }
        .to raise_error(ArgumentError, /the def is the default/)
    end
  end
end
# rubocop:enable RSpec/DescribeClass
