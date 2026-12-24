# frozen_string_literal: true

require "spec_helper"

# A travelog verb lives on `Scout`, and an example reaches it through the
# receiverless sugar `JourneyTestBench` mixes in. Adding one without the
# other leaves a verb that works in one place and is a NoMethodError in the
# other; every public method on either side is a verb, the machinery the
# bench drives a scout through, or a named exception below.
RSpec.describe JourneyTestBench do
  let(:scout_machinery) do
    %i[
      call checkpoint_target= companion_registry companions concierge courier enactor ends_at ends_at=
      ensure_started! faults integrate! integrated? isolate! isolated? journal journey journey_class
      journey_class_name minter outcome provisioner reached_target? registry running_travelog_body
      stage? stage_names standing start_lazily started? target_stage=
    ]
  end
  let(:sugar_helpers) do
    %i[clock current_bench current_scout journal journey_bench_posture journey_bench_scout_for
       method_missing scout_of ticks]
  end
  # `current_scout.can` is the spelling; `excurse` is the sugar that writes it.
  let(:scout_only_verbs) { %i[can] }
  # Composites over several scout verbs, with no single verb to mirror.
  let(:sugar_only_verbs) { %i[excurse given retrace walk] }

  let(:scout_public) { Journeys::Journey::TestBench::Scout.public_instance_methods(false) }
  let(:sugar_public) { described_class.public_instance_methods(false) }

  it "gives every scout verb its example sugar, and every sugar verb its scout verb" do
    scout_verbs = scout_public - scout_machinery - scout_only_verbs
    sugar_verbs = sugar_public - sugar_helpers - sugar_only_verbs

    expect(sugar_verbs).to match_array(scout_verbs)
  end

  it "names only methods that exist in its exceptions, so none goes stale" do
    expect(scout_public).to include(*scout_machinery, *scout_only_verbs)
    expect(sugar_public).to include(*sugar_helpers, *sugar_only_verbs)
  end
end
