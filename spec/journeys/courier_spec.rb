# frozen_string_literal: true

require "spec_helper"

# ADR-0019: inter-journey mail — needs ask the world, enactments tell it, mail is
# journeys talking to each other. ADR-0019.
#
# Nothing here is substituted: specs post real mail through the real courier
# (ADR-0019), so a green example is evidence about matching, ordering, and the
# transactional claim rather than about a stand-in.
RSpec.describe Journeys::Journey::Courier, type: :journey do
  before do
    stub_const("OrderMail", Data.define(:item_id))
    stub_const("DrawdownMail", Data.define(:reason))
  end

  # :reek:UtilityFunction — spec-local fixture builders hold no state.
  def receiving_journey(matching: nil)
    options = matching ? { matching: } : {}
    Class.new do
      include Journeys::Journey
      def self.name = "MailReceiverProbe"

      attr_reader :taken

      define_method(:appetite) { options }
      stage def collect = @taken = receive(**appetite)
    end.new
  end

  def courier = Journeys::Journey.ambient_outfit.courier

  describe "the null kit carries a real courier" do
    it "is not a null object, because a silent drop is what no courier may do" do
      expect(courier).to be_a(described_class)
    end

    it "mints one handle per journey, and the same one on every ask" do
      journey = receiving_journey
      first_ask = journey.journey_handle

      expect(journey.journey_handle).to be(first_ask)
    end

    it "mints a different handle for a different journey" do
      expect(receiving_journey.journey_handle).not_to be(receiving_journey.journey_handle)
    end
  end

  describe "post and receive" do
    it "hands over mail posted to the receiver's handle" do
      run = receiving_journey
      sender = receiving_journey
      sender.post(OrderMail.new(item_id: "abc"), to: run.journey_handle)

      run.traverse

      expect(run).to be_succeeded
      expect(run.taken).to eq(OrderMail.new(item_id: "abc"))
    end

    it "parks the receiver when nothing matches yet, without consuming anything" do
      run = receiving_journey(matching: OrderMail)
      run.post(DrawdownMail.new(reason: :done), to: run.journey_handle)

      run.traverse

      expect(run).to be_waiting
      expect(run).to be_awaiting_mail
      expect(courier.held_for(run.journey_handle).length).to eq(1)
    end

    it "walks on when the matching mail arrives, which is stage re-entrancy and nothing more" do
      run = receiving_journey(matching: OrderMail)
      run.traverse
      expect(run).to be_waiting

      run.post(OrderMail.new(item_id: "late"), to: run.journey_handle)
      run.traverse

      expect(run).to be_succeeded
      expect(run.taken.item_id).to eq("late")
    end

    it "matches on `===`, so a lambda over Ruby's own alternative pattern is a matcher" do
      inbound = ->(mail) { mail in OrderMail | DrawdownMail }
      run = receiving_journey(matching: inbound)
      run.post(DrawdownMail.new(reason: :closing), to: run.journey_handle)

      run.traverse

      expect(run.taken).to be_a(DrawdownMail)
    end

    it "takes them in arrival order within one queue" do
      run = receiving_journey(matching: OrderMail)
      %w[first second].each {|id| run.post(OrderMail.new(item_id: id), to: run.journey_handle) }

      run.traverse

      expect(run.taken.item_id).to eq("first")
    end

    it "describes what it is waiting for, in the wait and to the listeners" do
      seen = []
      run = receiving_journey(matching: OrderMail)
      run.journey_listeners << ->(event, _journey, **payload) { seen << [event, payload] }

      run.traverse

      expect(run.journey_wait.description).to eq("mail matching OrderMail")
      expect(seen).to include([:mail_awaited, { matching: "mail matching OrderMail" }])
    end
  end

  describe "the freight rule (ADR-0019)" do
    it "refuses mail that is not Ractor.shareable?, naming the class" do
      run = receiving_journey
      unshareable = Class.new { def initialize = @mutable = +"still writable" }.new

      expect { run.post(unshareable, to: run.journey_handle) }
        .to raise_error(Journeys::Journey::UnpostableMail, /not Ractor.shareable/)
    end

    it "is in the StageError family, so no failure path swallows a sender's bug" do
      expect(Journeys::Journey::UnpostableMail.ancestors)
        .to include(Journeys::Journey::StageError)
    end
  end

  describe "the claim is transactional with the stage (ADR-0019)" do
    # :reek:UtilityFunction — spec-local fixture builder holds no state.
    def snagging_receiver
      Class.new do
        include Journeys::Journey
        def self.name = "MailSnagProbe"

        attr_reader :attempts, :taken

        def initialize = @attempts = 0

        stage def collect
          @taken = receive(matching: OrderMail)
          @attempts += 1
          raise "not this time" if @attempts == 1
        end
      end.new
    end

    it "returns mail a snagged stage claimed, so the retry finds it again" do
      run = snagging_receiver
      run.post(OrderMail.new(item_id: "once"), to: run.journey_handle)

      run.traverse
      expect(run).to be_snagged
      expect(courier.held_for(run.journey_handle).length).to eq(1)

      run.traverse

      expect(run).to be_succeeded
      expect(run.taken.item_id).to eq("once")
    end

    it "keeps mail a committed stage claimed" do
      run = receiving_journey
      run.post(OrderMail.new(item_id: "gone"), to: run.journey_handle)

      run.traverse

      expect(courier.held_for(run.journey_handle)).to be_empty
    end
  end

  describe "the driving chain (ADR-0019)" do
    # :reek:UtilityFunction — spec-local fixture builders hold no state.
    def deputy_child_class
      Class.new do
        include Journeys::Journey
        def self.name = "MailDeputyProbe"

        attr_reader :taken

        stage def collect = @taken = receive(matching: OrderMail)
      end
    end

    def principal_class(child)
      Class.new do
        include Journeys::Journey
        def self.name = "MailPrincipalProbe"

        define_method(:worker) { child }
        stage def delegate = excurse(worker)
      end
    end

    it "lets a child claim mail addressed to the parent it is working for" do
      child = deputy_child_class.new
      parent = principal_class(child).new
      parent.post(OrderMail.new(item_id: "for-the-parent"), to: parent.journey_handle)

      parent.traverse

      expect(parent).to be_succeeded
      expect(child.taken.item_id).to eq("for-the-parent")
    end

    it "prefers the journey's own mail over the mail it is merely covering" do
      child = deputy_child_class.new
      parent = principal_class(child).new
      parent.post(OrderMail.new(item_id: "the-parent's"), to: parent.journey_handle)
      child.post(OrderMail.new(item_id: "the-child's"), to: child.journey_handle)

      parent.traverse

      expect(child.taken.item_id).to eq("the-child's")
    end
  end

  describe "the declared form (ADR-0019)" do
    # :reek:UtilityFunction — spec-local fixture builder holds no state.
    def declaring_journey
      Class.new do
        include Journeys::Journey
        def self.name = "MailDeclaredProbe"

        attr_reader :summary

        docket matching: OrderMail
        stage receive def apply_order!(order) = @summary = "order:#{order.item_id}"
      end.new
    end

    it "registers the appetite, so a dead declaration is reportable" do
      expect(declaring_journey.class.journey_declarations.receives.transform_values(&:matching))
        .to eq(apply_order: OrderMail)
    end

    it "leaves the parent's appetite alone when a subclass redeclares it" do
      parent = declaring_journey.class
      Class.new(parent) do
        docket matching: String
        receive def apply_order!(order) = order
      end

      expect(parent.journey_declarations.receives.fetch(:apply_order).matching).to eq(OrderMail)
    end

    it "walks as an ordinary stage under the name with the bang stripped" do
      expect(declaring_journey.itinerary).to include(:apply_order)
    end

    it "claims the declared mail and hands it to the raw body" do
      run = declaring_journey
      run.post(OrderMail.new(item_id: "declared"), to: run.journey_handle)

      run.traverse

      expect(run).to be_succeeded
      expect(run.summary).to eq("order:declared")
    end

    it "parks before the body runs, so a handler never starts on mail that never came" do
      run = declaring_journey.traverse

      expect(run).to be_awaiting_mail
      expect(run.summary).to be_nil
    end

    it "leaves the raw handler callable and off-manifest, which is what the bang announces" do
      run = declaring_journey

      expect(run.apply_order!(OrderMail.new(item_id: "direct"))).to eq("order:direct")
    end

    describe "the block form, which captures the handler instead of naming it" do
      # :reek:UtilityFunction — spec-local fixture builder holds no state.
      def block_form_journey
        Class.new do
          include Journeys::Journey
          def self.name = "MailBlockFormProbe"

          attr_reader :summary

          stage receive(:apply_order, matching: OrderMail) {|order| @summary = "order:#{order.item_id}" }
        end.new
      end

      it "registers the same appetite the def form does" do
        expect(block_form_journey.class.journey_declarations.receives.keys).to eq([:apply_order])
      end

      it "claims the declared mail and runs the block in the journey's own context" do
        run = block_form_journey
        run.post(OrderMail.new(item_id: "blocked"), to: run.journey_handle)

        run.traverse

        expect(run).to be_succeeded
        expect(run.summary).to eq("order:blocked")
      end

      it "parks before the block runs, exactly as the def form does" do
        run = block_form_journey.traverse

        expect(run).to be_awaiting_mail
        expect(run.summary).to be_nil
      end

      it "authors no method name, so it needs no bang and defines no raw form" do
        expect(block_form_journey).not_to respond_to(:apply_order!)
      end
    end

    it "refuses a declaration whose handler does not exist yet" do
      expect {
        Class.new do
          include Journeys::Journey
          def self.name = "MailForwardProbe"
          receive :never_written
        end
      }.to raise_error(ArgumentError, /no never_written! to run/)
    end

    it "rejects an option no declaration knows" do
      expect {
        Class.new do
          include Journeys::Journey
          def self.name = "MailBadOptionProbe"
          receive def whatever!(mail) = mail
          receive :whatever, timeout: 30
        end
      }.to raise_error(ArgumentError, /timeout/)
    end
  end

  describe "a party that talks to itself (ADR-0019)" do
    # A member that waits for mail and then answers it, so a party where
    # somebody speaks first gets all the way round.
    # :reek:UtilityFunction — spec-local fixture builder holds no state.
    def conversing_class
      Class.new do
        include Journeys::Journey
        def self.name = "MailPartyProbe"

        attr_reader :heard

        def initialize(reply_to: nil) = @reply_to = reply_to

        stage def listen = @heard = receive(matching: OrderMail)
        # `-` on the interpolated string because the freight gate means it: an
        # unfrozen String makes the whole Data unshareable, spec or no spec.
        stage def answer = @reply_to && post(OrderMail.new(item_id: -"re:#{@heard.item_id}"), to: @reply_to)
      end
    end

    def party_of(*children)
      Class.new do
        include Journeys::Journey
        def self.name = "MailPartyOwnerProbe"

        attr_reader :muster

        define_method(:members) { children }
        stage def send_party = @party = members.map {|child| detach(child) }
        stage def call_roll = @muster = rejoin(@party, on_error: :return)
      end.new
    end

    it "resolves a conversation in rounds, since a member freed later still runs" do
      speaker = conversing_class.new
      answerer = conversing_class.new(reply_to: speaker.journey_handle)
      speaker.post(OrderMail.new(item_id: "opening"), to: answerer.journey_handle)

      party_of(answerer, speaker).traverse

      expect(speaker.heard.item_id).to eq("re:opening")
    end

    it "reports a deadlock rather than hanging, naming who waits for what" do
      party = party_of(conversing_class.new, conversing_class.new).tap(&:traverse)

      expect(party.muster.arrived).to be_empty
      expect(party.muster.troubled.map {|trouble| trouble.reason.description })
        .to all(eq("mail matching OrderMail"))
    end
  end

  describe "mail for a journey that is over (ADR-0019)" do
    it "is held and announced rather than dropped or rerouted to a parent" do
      seen = []
      run = receiving_journey
      run.journey_listeners << ->(event, _journey, **payload) { seen << [event, payload] }
      run.post(OrderMail.new(item_id: "claimed"), to: run.journey_handle)
      run.traverse

      run.post(OrderMail.new(item_id: "too-late"), to: run.journey_handle)

      expect(seen.map(&:first)).to include(:mail_unclaimed)
      expect(courier.held_for(run.journey_handle).map(&:item_id)).to eq(["too-late"])
    end
  end

  describe "a stage that abandons itself after claiming mail" do
    # The claim is provisional until the stage commits (ADR-0019), and this
    # stage never does: `abandon!` ends the run — closing the handle —
    # before `collect` returns. A claim still staged at that moment used to
    # vanish with no event, unlike every other path through this courier.
    def self_abandoning_receiver
      Class.new do
        include Journeys::Journey
        def self.name = "MailSnagAbandonProbe"

        stage def collect
          receive(matching: OrderMail)
          abandon!(:mandate_revoked)
        end
      end.new
    end

    it "holds and announces the claim instead of dropping it" do
      seen = []
      run = self_abandoning_receiver
      run.journey_listeners << ->(event, _journey, **payload) { seen << [event, payload] }
      run.post(OrderMail.new(item_id: "staged"), to: run.journey_handle)

      run.traverse

      expect(seen.map(&:first)).to include(:mail_unclaimed)
      expect(courier.held_for(run.journey_handle).map(&:item_id)).to eq(["staged"])
    end

    def self_abandoning_deputy_class
      Class.new do
        include Journeys::Journey
        def self.name = "MailDeputyAbandonProbe"

        stage def collect
          receive(matching: OrderMail)
          abandon!(:mandate_revoked)
        end
      end
    end

    def principal_abandon_probe(worker)
      Class.new do
        include Journeys::Journey
        def self.name = "MailPrincipalAbandonProbe"

        define_method(:initialize) {|worker:| @worker = worker }
        define_method(:worker) { @worker }
        stage def delegate = excurse(worker)
      end.new(worker:)
    end

    # A deputized claim's origin queue is the principal's, not the deputy's
    # own (ADR-0019) — settling it as uncommitted has to requeue it there,
    # same as an ordinary snag would, rather than under the handle that is
    # closing.
    it "requeues a claim taken from the principal's queue onto the principal, not the deputy" do
      deputy = self_abandoning_deputy_class.new
      principal = principal_abandon_probe(deputy)
      principal.post(OrderMail.new(item_id: "for-the-principal"), to: principal.journey_handle)

      principal.traverse

      expect(courier.held_for(principal.journey_handle).map(&:item_id)).to eq(["for-the-principal"])
      expect(courier.held_for(deputy.journey_handle)).to be_empty
    end
  end
end
