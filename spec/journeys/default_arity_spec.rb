# frozen_string_literal: true

require "spec_helper"

# Whether a need's default asks for the instance (ADR-0038) is read from its
# parameters, as a lambda would read them, so a block's leniency about
# missing arguments never decides it.
RSpec.describe Journeys::Journey::DefaultArity do
  def arity(&block) = described_class.of(block)

  it "a block with no parameters takes no instance" do
    expect(arity { :answer })
      .to have_attributes(takes_instance?: false, requires_instance?: false, positional_count: 0)
  end

  it "|id| and _1 require the instance" do
    expect(arity {|id| id })
      .to have_attributes(takes_instance?: true, requires_instance?: true, positional_count: 1)
    expect(arity { _1 }).to have_attributes(takes_instance?: true, requires_instance?: true)
  end

  it "|id = nil| takes the instance without requiring it" do
    expect(arity {|id = nil| id }).to have_attributes(takes_instance?: true, requires_instance?: false)
  end

  it "|*ids| takes the instance without requiring it" do
    expect(arity {|*ids| ids }).to have_attributes(takes_instance?: true, requires_instance?: false)
  end

  it "keyword parameters are not positional" do
    expect(arity {|key:| key })
      .to have_attributes(takes_instance?: false, requires_instance?: false, positional_count: 0)
  end

  it "reads a Method's parameters for the raw rung" do
    host = Class.new do
      def with_instance!(id) = id
      def without_instance! = :plain
    end.new

    expect(described_class.of(host.method(:with_instance!))).to have_attributes(requires_instance?: true)
    expect(described_class.of(host.method(:without_instance!))).to have_attributes(takes_instance?: false)
  end

  it "counts the named positional parameters, leaving a splat out" do
    expect(arity {|first, second = nil, *rest| [first, second, rest] })
      .to have_attributes(named_positional_count: 2)
    expect(arity {|*rest| rest }).to have_attributes(named_positional_count: 0)
  end

  it "takes keywords when it names one, required or optional, or a double splat" do
    expect(arity {|key:| key }).to have_attributes(takes_keywords?: true)
    expect(arity {|key: nil| key }).to have_attributes(takes_keywords?: true)
    expect(arity {|**options| options }).to have_attributes(takes_keywords?: true)
    expect(arity {|*rest| rest }).to have_attributes(takes_keywords?: false)
  end
end
