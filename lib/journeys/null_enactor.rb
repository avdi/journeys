# frozen_string_literal: true

module Journeys
  module Journey
    # The production default enactor: intercepts nothing, so every
    # enactment runs its action for real. The dual of NullProvisioner.
    class NullEnactor
      def call(_name, args, kwargs, action) = Hole.within(:command) { action.call(*args, **kwargs) }
    end
  end
end
