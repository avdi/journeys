# frozen_string_literal: true

require "spec_helper"

# A durable parent that waits behind a child: the child crosses a reload only
# inside a snapshot member.
module UnheldWaitingChildSpec
  class Poll
    include Journeys::Journey
    snapshot :polls

    stage def ask
      @polls = @polls.to_i + 1
      return if @polls > 1

      wait for: 30
      stage :ask
    end
  end

  class Fresh
    include Journeys::Journey::Durable

    stage def poll = excurse(Poll)
  end

  class Held
    include Journeys::Journey::Durable

    snapshot poll_run: Poll
    stage def poll = excurse(@poll_run ||= Poll.new)
  end

  class Namesake
    include Journeys::Journey::Durable

    snapshot poll: Poll
    stage def ask = excurse(Poll)
  end

  class Slotted
    include Journeys::Journey::Durable

    snapshot poll_run: Poll
    excursion :poll_run, Poll
    stage def poll = poll_run
  end

  class Linger
    include Journeys::Journey

    stage def ask = wait(for: 30)
  end

  class Scattered
    include Journeys::Journey::Durable

    stage def poll = rejoin([detach(Linger), detach(Linger)])
  end

  class Gathered
    include Journeys::Journey::Durable

    snapshot polls: [Linger], straggler: Linger

    stage def poll
      @polls ||= [detach(Linger)]
      @straggler ||= detach(Linger)
      rejoin([*@polls, @straggler])
    end
  end
end

RSpec.describe Journeys::Journey::Diagnostics::UnheldWaitingChildListener do
  let(:findings) { [] }

  def drive(klass)
    havens = Journeys::Journey::HavenRegistry.new(klass.name => Journeys::Journey::MemoryHaven.new)
    outfit = Journeys::Journey.default_outfit.with(listeners: [described_class.new])
    Journeys::Journey.with_havens(havens) do
      Journeys::Journey::Diagnostics.reporting_to(findings.method(:<<)) do
        Journeys::Journey.outfitted(outfit) { klass.new.traverse(wait: false) }
      end
    end
  end

  it "reports a waiting child that no snapshot member holds" do
    drive(UnheldWaitingChildSpec::Fresh)

    expect(findings.map(&:to_s)).to contain_exactly(
      a_string_matching(/Fresh waits at :poll behind a .*Poll that no snapshot member holds.*snapshot child: .*Poll/)
    )
  end

  it "reports a child built by class beside an unfilled member of the class's name" do
    drive(UnheldWaitingChildSpec::Namesake)

    expect(findings.map(&:to_s)).to contain_exactly(a_string_matching(/Namesake waits at :ask behind/))
  end

  it "reports each detached child that no snapshot member holds, when the parent parks" do
    drive(UnheldWaitingChildSpec::Scattered)

    expect(findings.map(&:to_s)).to contain_exactly(
      *Array.new(2) { a_string_matching(/Scattered waits at :poll with a detached .*Linger that no snapshot member/) }
    )
  end

  it "says nothing when a member holds the detached child, alone or in a list" do
    drive(UnheldWaitingChildSpec::Gathered)

    expect(findings).to be_empty
  end

  it "says nothing when a member holds the child, by hand or through the excursion macro" do
    drive(UnheldWaitingChildSpec::Held)
    drive(UnheldWaitingChildSpec::Slotted)

    expect(findings).to be_empty
  end
end
