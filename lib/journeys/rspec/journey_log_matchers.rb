# frozen_string_literal: true

# `have_walked_in_order(*stages)` claims only the order an example cares
# about: each named stage appears in the journey's log, in the order given,
# with any other stage free to walk between them. A name repeated in the list
# claims a repeated walk. An empty list, or a name that isn't on the journey's
# itinerary, raises, so neither can pass or fail for the wrong reason.
module JourneyLogMatchers
  class HaveWalkedInOrder
    def initialize(stages) = @expected = stages.map(&:to_s)

    def matches?(journey)
      @journey = journey
      refuse_unclaimable_stages
      @first_unwalked_index = find_first_unwalked_index
      @first_unwalked_index.nil?
    end

    def failure_message
      "expected the journey to have walked, in order:\n  #{marked_expectation}\n" \
        "#{unwalked_explanation}\nits log:\n  #{log.join(' ')}"
    end

    def failure_message_when_negated
      "expected the journey not to have walked, in order:\n  #{@expected.join(' ')}\n" \
        "its log:\n  #{log.join(' ')}"
    end

    def description = "have walked #{@expected.join(', ')} in order"

    private

    def log = @journey.log

    def itinerary = @journey.itinerary.map(&:to_s)

    def refuse_unclaimable_stages
      raise ArgumentError, "name at least one stage" if @expected.empty?

      unknown = @expected - itinerary
      if unknown.any?
        raise ArgumentError,
              "not on #{@journey.class}'s itinerary: #{unknown.join(', ')} (it has #{itinerary.join(', ')})"
      end
    end

    def find_first_unwalked_index
      cursor = 0
      @expected.index do |stage|
        steps_ahead = log.drop(cursor).index(stage)
        cursor += steps_ahead + 1 if steps_ahead
        steps_ahead.nil?
      end
    end

    def marked_expectation = @expected.each_with_index.map {|stage, index| marked(stage, index) }.join(" ")

    def marked(stage, index) = index == @first_unwalked_index ? ">>#{stage}<<" : stage

    def unwalked_explanation
      stage = @expected[@first_unwalked_index]
      if log.include?(stage)
        "#{stage} was walked, but not after #{@expected[@first_unwalked_index - 1]}"
      else
        "#{stage} was never walked"
      end
    end
  end

  def have_walked_in_order(*stages) = HaveWalkedInOrder.new(stages)
end

RSpec.configure do |config|
  config.include JourneyLogMatchers
end
