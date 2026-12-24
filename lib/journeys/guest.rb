# frozen_string_literal: true

module Journeys
  module Journey
    # One drive of one journey, on its own fiber, as the fiber outfit's desk sees
    # it (ADR-0021). Every guest is in exactly one of four states: up (runnable),
    # asleep on a wait (parked), waiting on guests it sent ahead (awaiting),
    # or checked out (done).
    #
    # The fiber is minted where the guest is spawned rather than where it is
    # first resumed, because fiber storage is inherited at creation and
    # `Journey.ambient_outfit` lives there: a child spawned inside an outfitted
    # block must wake up wearing the same outfit.
    #
    # :reek:TooManyInstanceVariables — one per thing a guest is: its fiber, what
    # it answered, what went wrong, whether it is done, who it sent ahead, what
    # it is parked on, and whether it may be waited for.
    class Guest
      attr_reader :wait, :value, :error

      def initialize(&)
        @fiber = Fiber.new do
          # rubocop:disable Lint/RescueException
          begin
            @value = yield
          rescue Exception => caught
            @error = caught
          end
          # rubocop:enable Lint/RescueException
          @done = true
        end
      end

      # Sent ahead: the guests this one waits on before it can move again.
      def await(guests) = @awaited = guests

      # :reek:BooleanParameter — `blocking:` is the concierge protocol's own
      # flag, carried here so the desk can honor a `wait: false` drive.
      def park(wait, blocking:)
        @wait = wait
        @blocking = blocking
      end

      # Whatever the desk decided, handed back as the value of the `Fiber.yield`
      # the guest suspended on.
      def resume(verdict)
        @wait = nil
        @awaited = nil
        @fiber.resume(verdict)
      end

      def done? = @done == true

      # :reek:NilCheck — a wait's presence is what parked means, exactly as it
      # is on the Outcome.
      def parked? = !@wait.nil?

      def blocking? = @blocking == true

      def runnable? = !done? && !parked? && arrivals_in?

      # :reek:NilCheck — a guest that sent nobody ahead waits on nobody.
      def arrivals_in? = @awaited.nil? || @awaited.all?(&:done?)
    end
  end
end
