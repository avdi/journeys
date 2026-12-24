# frozen_string_literal: true

require "spec_helper"

# The lockstep promise (ADR-0019, ADR-0018), checked rather than asserted: the same tree,
# driven twice, differing only in the outfit it wears. A fiber outfit schedules
# where the inline loop queues — and that is *all* it does, so every stage, every
# register, every listener event, and every claim must come out identical.
#
# The battery below is the acid test for the whole layer: needs, enactments,
# excursions, guides, detachments, succession, mail, waits, diversions, and
# every kind of trouble. Each scenario is built fresh inside each outfit, so the
# two runs share nothing but their source.
#
# Waiting is deliberately out of scope here, and every drive says `wait: false`
# for that reason: *how* an outfit waits is exactly what it is entitled to differ
# about, and `fiber_concierge_spec` is where that difference is the subject.
#
# The instance variables below belong to the fixture journeys.
RSpec.describe Journeys::Journey::FiberConveyance do
  # ── The two outfits under comparison ──────────────────────────────────────
  #
  # Each gets its own courier and its own desk: a shared one would let the first
  # run's undelivered mail decide the second run's answers.

  def inline_outfit
    ambient_outfit.with(conveyance: nil,
                        concierge: Journeys::Journey::TestConcierge.new(clock:),
                        courier: Journeys::Journey::Courier.new)
  end

  def fiber_outfit
    Journeys::Journey
      .fiber_outfit(concierge: Journeys::Journey::TestFiberConcierge.new(clock:))
      .with(courier: Journeys::Journey::Courier.new)
  end

  def now = Time.zone.local(2026, 7, 26, 12, 0, 0)

  def clock = Journeys::Journey::VirtualClock.new(now:)

  # ── What "identical" means ────────────────────────────────────────────────

  # Every event the whole tree fired, in order, with each payload reduced to
  # what is comparable across two runs of two different object graphs.
  def observe(outfit, scenario)
    chronicle = []
    watching = [recorder(chronicle), Journeys::Journey::StepCapListener.new]
    Journeys::Journey.outfitted(outfit.with(listeners: outfit.listeners + watching)) do
      root = scenario.call(->(journey) { journey.traverse(wait: false) })
      { chronicle:, root: portrait(root) }
    end
  end

  def recorder(chronicle)
    lambda do |event, journey, **payload|
      chronicle << [name_of(journey), event, payload.transform_values {|value| reduce(value) }]
    end
  end

  # :reek:FeatureEnvy — a portrait is made of the journey, which is the point.
  def portrait(journey)
    { log: journey.log, cursor: journey.stage, error: reduce(journey.error),
      failed: journey.failed?, on_wait: journey.waiting?,
      succeeded: journey.succeeded?, enacted: journey.journey_enacted.to_data.keys.sort }
  end

  # :reek:UtilityFunction :reek:ManualDispatch — a fixture says its own name; a
  # journey the framework made up (a guide) answers with its class.
  def name_of(journey)
    journey.respond_to?(:journey_name) ? journey.journey_name : journey.class.name.to_s
  end

  # Two runs build two object graphs, so identity can never match and must not be
  # what is compared: everything reduces to what it *is*, not which one it is.
  # :reek:FeatureEnvy :reek:NilCheck :reek:DuplicateMethodCall :reek:TooManyStatements
  # — a codec is a case over the value, and the empty case is a value too.
  def reduce(value)
    case value
    when nil, Symbol, String, Integer, true, false then value
    when Exception then "#{value.class}: #{value.message}"
    when Journeys::Journey::Wait then value.description
    when Journeys::Journey then name_of(value)
    when Module then value.name
    when Array then value.map {|element| reduce(element) }
    else value.class.name
    end
  end

  # ── The fixtures ──────────────────────────────────────────────────────────
  #
  # Anonymous classes are named deliberately: a synthesized excursion key and a
  # transcript entry are both made from the class name, and two runs must agree
  # on them.

  def named(name, klass)
    klass.define_singleton_method(:name) { name }
    klass.define_method(:journey_name) { name }
    klass
  end

  before { stub_const("OrderMail", Data.define(:item_id)) }

  # Each scenario is handed the drive so it can re-enter as many times as the
  # behavior under test needs, and answers with the journey to be portrayed.
  def scenarios
    {
      "an ordinary arrival" => ->(drive) { drive.call(plain_class.new) },
      "a snag, and the retry that clears it" => method(:snag_and_retry),
      "a declared failure" => ->(drive) { drive.call(failing_class.new) },
      "a raised error the class declared terminal" => ->(drive) { drive.call(fail_on_class.new) },
      "a diversion taken from inside a stage" => ->(drive) { drive.call(diverting_class.new) },
      "a tail call to a successor" => ->(drive) { drive.call(succeeding_class.new) },
      "needs, provided and defaulted" => method(:needs_run),
      "enactments, handed over and elided" => ->(drive) { drive.call(enacting_class.new) },
      "an excursion that arrives" => method(:clean_excursion),
      "an excursion whose child fails" => method(:failed_excursion),
      "an excursion whose trouble is a value" => method(:returned_trouble),
      "an excursion two deep" => method(:deep_excursion),
      "a guide that re-creates a failing child" => method(:guided_retries),
      "a party that all arrives" => method(:clean_party),
      "a party with a member in trouble" => method(:troubled_party),
      "a party nobody can free" => method(:stuck_party),
      "mail claimed by the stage that asked for it" => method(:claimed_mail),
      "mail that has not arrived yet" => method(:awaited_mail),
      "a conversation between detached siblings" => method(:conversing_party),
      "a wait already due" => ->(drive) { drive.call(due_wait_class.new) },
      "a wait nobody waits out" => ->(drive) { drive.call(pending_wait_class.new) },
      "a wait, and the re-entry that clears it" => method(:wait_and_re_entry),
      "an excursion whose child is the one waiting" => method(:waiting_child),
      "a party whose members are all waiting" => method(:waiting_party),
    }
  end

  def plain_class
    named("plain", Class.new do
      include Journeys::Journey

      stage def first = @first = :done
      stage def second = @second = :done
    end)
  end

  def snag_and_retry(drive)
    run = named("snagger", Class.new do
      include Journeys::Journey

      def initialize = @attempts = 0

      stage def flaky
        @attempts += 1
        raise "not yet" if @attempts == 1
      end
    end).new
    Array.new(2) { drive.call(run) }.last
  end

  def failing_class
    named("failer", Class.new do
      include Journeys::Journey

      stage def give_up = fail!(:no_use)
    end)
  end

  def fail_on_class
    named("terminal", Class.new do
      include Journeys::Journey

      fail_on ArgumentError, reason: :argument_was_wrong

      stage def refuse = raise(ArgumentError, "an answer, not an outage")
    end)
  end

  def diverting_class
    named("diverter", Class.new do
      include Journeys::Journey

      stage def choose = stage(:aside)
      stage def after = @after = :done
      diversion def aside = @aside = :done
    end)
  end

  def succeeding_class
    heir = plain_class
    named("predecessor", Class.new do
      include Journeys::Journey

      define_method(:successor_class) { heir }
      stage def hand_over = relay(successor_class)
    end)
  end

  def needs_run(drive)
    run = named("needy", Class.new do
      include Journeys::Journey

      stage def gather
        @collaborator = repository
        @reading = need(:reading) { :from_the_block }
      end

      need(:repository) { :the_default_one }
    end).new
    run.provisioner = { reading: :provided }
    drive.call(run)
  end

  def enacting_class
    named("enacting_run", Class.new do
      include Journeys::Journey

      stage def hand_over = 2.times { stamp(item_id: "a") }

      docket unique_by: ->(item_id:) { item_id }
      enact def stamp!(item_id:) = item_id
    end)
  end

  def owner_of(child, name = "owner")
    named(name, Class.new do
      include Journeys::Journey

      define_method(:journey_child) { child }
      stage def send_child = excurse(journey_child)
      stage def after = @after = :done
    end)
  end

  def clean_excursion(drive) = drive.call(owner_of(plain_class.new).new)

  def failed_excursion(drive) = drive.call(owner_of(failing_class.new).new)

  def deep_excursion(drive) = drive.call(owner_of(owner_of(plain_class.new, "middle").new).new)

  def returned_trouble(drive)
    child = failing_class.new
    run = named("catcher", Class.new do
      include Journeys::Journey

      attr_reader :trouble

      define_method(:journey_child) { child }
      stage def attempt = @trouble = excurse(journey_child, on_error: :return)
    end).new
    drive.call(run)
  end

  # :reek:DuplicateMethodCall — two fixture classes, each including the module.
  def guided_retries(drive)
    attempts = 0
    flaky = named("flaky", Class.new do
      include Journeys::Journey

      define_method(:one_more!) { attempts += 1 }
      stage def try_it = one_more! < 3 ? fail!(:again) : :on_the_third_go
    end)
    run = named("guided", Class.new do
      include Journeys::Journey

      define_method(:child_class) { flaky }
      stage def attempt = excurse(child_class, retries: 3)
    end).new
    drive.call(run)
  end

  def party_of(*children, reading: :return)
    named("party", Class.new do
      include Journeys::Journey

      attr_reader :muster

      define_method(:journey_party) { children }
      define_method(:journey_reading) { reading }
      stage def send_party = @party = journey_party.map {|child| detach(child) }
      stage def call_roll = @muster = rejoin(@party, on_error: journey_reading)
    end)
  end

  def clean_party(drive) = drive.call(party_of(plain_class.new, plain_class.new).new)

  def troubled_party(drive) = drive.call(party_of(plain_class.new, failing_class.new).new)

  def stuck_party(drive) = drive.call(party_of(listener_class.new, listener_class.new).new)

  def listener_class(name = "listener")
    named(name, Class.new do
      include Journeys::Journey

      attr_reader :heard

      stage def listen = @heard = receive(matching: OrderMail)
    end)
  end

  def speaker_class(handle)
    named("speaker", Class.new do
      include Journeys::Journey

      define_method(:addressee) { handle }
      stage def think = nil
      stage def speak = post(OrderMail.new(item_id: "opening"), to: addressee)
    end)
  end

  # :reek:FeatureEnvy — posting to the run before driving it is about the run.
  def claimed_mail(drive)
    run = listener_class.new
    run.post(OrderMail.new(item_id: "early"), to: run.journey_handle)
    drive.call(run)
  end

  def awaited_mail(drive) = drive.call(listener_class.new)

  def conversing_party(drive)
    listener = listener_class.new
    drive.call(party_of(listener, speaker_class(listener.journey_handle).new).new)
  end

  def due_wait_class
    appointed = now - 1
    named("punctual", Class.new do
      include Journeys::Journey

      define_method(:appointment) { appointed }
      stage def hold = wait(until: appointment)
    end)
  end

  def pending_wait_class
    named("patient", Class.new do
      include Journeys::Journey

      stage def hold = wait(for: 300)
    end)
  end

  # A drive that asked to be told rather than made to wait is asking on behalf of
  # its whole tree, so neither of these may wait anywhere below the root.
  def waiting_child(drive) = drive.call(owner_of(pending_wait_class.new).new)

  def waiting_party(drive)
    drive.call(party_of(pending_wait_class.new, pending_wait_class.new).new)
  end

  # The one re-entry the two desks agree about without either of them waiting:
  # the clock moves because the spec moved it, which is the seam both share.
  # :reek:DuplicateMethodCall :reek:FeatureEnvy — driving twice around the move
  # is the scenario.
  def wait_and_re_entry(drive)
    run = pending_wait_class.new
    drive.call(run)
    Journeys::Journey.ambient_outfit.concierge.advance(300)
    drive.call(run)
  end

  # ── The comparison ────────────────────────────────────────────────────────

  it "covers every part of the layer, so a green run is evidence about all of it" do
    expect(scenarios.length).to be >= 20
  end

  it "drives every scenario identically under both outfits" do
    diverged = scenarios.filter_map {|description, scenario|
      inline = observe(inline_outfit, scenario)
      fiber = observe(fiber_outfit, scenario)
      description unless fiber == inline
    }

    expect(diverged).to be_empty
  end

  it "reports what diverged, so a red run says where to look" do
    scenarios.each do |description, scenario|
      inline = observe(inline_outfit, scenario)
      fiber = observe(fiber_outfit, scenario)

      expect(fiber[:root]).to eq(inline[:root]), "registers diverged: #{description}"
      expect(fiber[:chronicle]).to eq(inline[:chronicle]), "events diverged: #{description}"
    end
  end

  it "actually exercises each scenario, rather than agreeing about nothing" do
    silent = scenarios.reject {|_name, scenario| observe(fiber_outfit, scenario)[:chronicle].any? }

    expect(silent.keys).to be_empty
  end

  it "compares a transcript with substance in it, not a handful of events" do
    events = scenarios.sum {|_name, scenario| observe(fiber_outfit, scenario)[:chronicle].length }

    expect(events).to be >= 350
  end
end
