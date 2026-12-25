RSpec.describe Smallpress::RetryOnGuide, type: :journey do
  subject(:guide) { described_class.new(-> { children.shift }, reason: :busy, times: 2) }

  let(:child_class) do
    Class.new do
      include Journeys::Journey

      def initialize(ending) = @ending = ending

      stage def work
        fail!(@ending) if @ending.is_a?(Symbol)
        raise @ending if @ending
      end
    end
  end
  let(:children) { endings.map { |ending| child_class.new(ending) } }
  let(:endings) { [ nil ] }

  travelog :default do
    traverse
  end

  it "drives the child once when the child finishes" do
    run = retrace

    expect(run).to be_succeeded
    expect(run.journey_guided).to be_succeeded
    expect(children).to be_empty
  end

  context "when the child fails for the reason, then finishes" do
    let(:endings) { [ :busy, :busy, nil ] }

    it "makes a new child for each attempt, and hands back the last" do
      run = retrace

      expect(run).to be_succeeded
      expect(run.journey_guided).to be_succeeded
      expect(children).to be_empty
    end
  end

  context "when the child fails for the reason more times than allowed" do
    let(:endings) { [ :busy, :busy, :busy, nil ] }

    it "fails for the child's reason after the last attempt" do
      retrace(to: :attempt)
      2.times { continue(expect: :attempt) }

      run = continue(expect: be_failed)

      expect(run.error).to eq(:busy)
      expect(children.size).to eq(1)
    end
  end

  context "when the child fails for another reason" do
    let(:endings) { [ :refused, nil ] }

    it "fails at once, for that reason" do
      run = walk(:attempt, expect: be_failed)

      expect(run.error).to eq(:refused)
      expect(children.size).to eq(1)
    end
  end

  context "when the child snags" do
    let(:endings) { [ IOError.new("down"), nil ] }

    it "snags, and makes no new child" do
      run = walk(:attempt, expect: be_snagged)

      expect(run.error).to be_a(IOError)
      expect(children.size).to eq(1)
    end
  end
end
