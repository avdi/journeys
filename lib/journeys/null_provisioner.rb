# frozen_string_literal: true

module Journeys
  module Journey
    # The production default provisioner: it provides nothing, so every need
    # falls to its own default block. `UNSET` is Journey's private
    # "unprovided" sentinel, reachable here by lexical nesting.
    class NullProvisioner
      def [](_name) = UNSET
    end
  end
end
