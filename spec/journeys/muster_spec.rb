# frozen_string_literal: true

require "spec_helper"

# ADR-0017: detach / rejoin — splitting the party.
# ADR-0014, ADR-0017.
#
# The instance variables below belong to the fixture *journeys* — they are stage
# bodies, not example state — so the usual "no ivars in specs" rule is reading
# the wrong scope.
# rubocop:disable RSpec/InstanceVariable
RSpec.describe Journeys::Journey::Muster do
  before { stub_const("DetachProbeError", Class.new(StandardError)) }

  # :reek:UtilityFunction — spec-local fixture builders hold no state.
  # :reek:BooleanParameter — the fixture's whole job is to be told how to behave.
  def page_class
    Class.new do
      include Journeys::Journey
      def self.name = "DetachPageProbe"

      attr_reader :page

      def initialize(url:, fails: false, snags: false)
        @url = url
        @fails = fails
        @snags = snags
      end

      stage def fetch
        raise DetachProbeError, "no route to #{@url}" if @snags
        fail!(:gone) if @fails

        @page = "page:#{@url}"
      end
    end
  end

  # :reek:UtilityFunction
  def fetcher_class(child_class, &collect)
    Class.new do
      include Journeys::Journey
      def self.name = "DetachFetcherProbe"

      attr_accessor :requests
      attr_reader :fetches, :outcome

      define_method(:page_class) { child_class }

      stage def start = @fetches = requests.map {|request| detach(page_class, **request) }
      stage :collect
      define_method(:collect, &collect)
    end
  end

  def plainly_rejoining(requests)
    fetcher_class(page_class) { @outcome = rejoin(@fetches) }
      .new.tap {|run| run.requests = requests }
  end

  def returning_trouble(requests)
    fetcher_class(page_class) { @outcome = rejoin(@fetches, on_error: :return) }
      .new.tap {|run| run.requests = requests }
  end

  describe "detach" do
    it "builds a child without driving it" do
      run = plainly_rejoining([{ url: "a" }])
      run.traverse(to: :collect)

      expect(run.fetches.length).to eq(1)
      expect(run.fetches.first).not_to be_started
    end

    it "kits the child out as an excursion would, so the party shares a context" do
      run = plainly_rejoining([{ url: "a" }])
      run.provisioner = { anything: :from_the_parent }
      run.traverse(to: :collect)

      expect(run.fetches.first.journey_provisioner).to eq(anything: :from_the_parent)
    end
  end

  describe "rejoin" do
    it "drives the whole party and hands back the children" do
      run = plainly_rejoining([{ url: "a" }, { url: "b" }]).traverse

      expect(run).to be_succeeded
      expect(run.outcome.map(&:page)).to eq(["page:a", "page:b"])
    end

    it "takes a lone detachment as readily as a party" do
      run = fetcher_class(page_class) { @outcome = rejoin(@fetches.first) }.new
      run.requests = [{ url: "a" }]
      run.traverse

      expect(run.outcome.map(&:page)).to eq(["page:a"])
    end

    it "attempts every child before deciding, so one snag cannot strand the rest" do
      run = plainly_rejoining([{ url: "a", snags: true }, { url: "b" }]).traverse

      expect(run).to be_snagged
      expect(run.fetches.last.page).to eq("page:b")
    end
  end

  describe "the muster" do
    it "describes who arrived and who came back hurt" do
      run = returning_trouble([{ url: "a" }, { url: "b", fails: true }]).traverse

      expect(run).to be_succeeded
      expect(run.outcome).to be_a(described_class)
      expect(run.outcome.arrived.map(&:page)).to eq(["page:a"])
      expect(run.outcome.troubled.map(&:failed)).to eq([true])
    end

    it "is made of Troubles, so one handler shape covers a child and a party alike" do
      run = returning_trouble([{ url: "a", snags: true }]).traverse

      trouble = run.outcome.troubled.first
      expect(trouble).to be_a(Journeys::Journey::Trouble)
      expect(trouble).to be_snagged
      expect(trouble.reason).to be_a(DetachProbeError)
    end

    it "appears only when there was trouble to describe" do
      run = returning_trouble([{ url: "a" }]).traverse

      expect(run.outcome).to be_an(Array)
    end

    it "deconstructs by keys" do
      muster = described_class.new(arrived: [:a], troubled: [])

      expect(muster.deconstruct_keys(nil)).to eq(arrived: [:a], troubled: [])
    end
  end

  describe "propagating a party's trouble" do
    it "snags the owner on a snag, so the rejoin is retryable" do
      expect(plainly_rejoining([{ url: "a", snags: true }]).traverse).to be_snagged
    end

    it "fails the owner when a child declared failure" do
      expect(plainly_rejoining([{ url: "a", fails: true }]).traverse).to be_failed
    end

    it "reports a failure ahead of a snag, since the failure is what ends the run" do
      party = [{ url: "a", snags: true }, { url: "b", fails: true }]

      expect(plainly_rejoining(party).traverse).to be_failed
    end
  end

  describe "a parked rejoin is resumable" do
    it "rejoins what arrived rather than re-driving it" do
      run = plainly_rejoining([{ url: "a" }, { url: "b", snags: true }])
      run.traverse
      arrived = run.fetches.first
      log_before = arrived.log.dup

      run.continue

      expect(arrived.log).to eq(log_before)
    end
  end
end
# rubocop:enable RSpec/InstanceVariable
