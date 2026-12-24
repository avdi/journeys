# frozen_string_literal: true

module Journeys
  module Journey
    # Who is at the desk right now, and who moves next (ADR-0021). The concierge
    # decides *whether* it is a time to move; the lobby knows *whom* — which is
    # the same division `Concierge` and `WakeDesk` already hold to.
    #
    # Resuming happens here and nowhere else, so "the guest that is running" is
    # one fact in one place: `current` is what tells `attend` whether it is being
    # asked from inside the lobby or from a plain drive that merely shares the
    # outfit.
    class Lobby
      attr_reader :current

      def initialize
        @guests = []
        @current = nil
      end

      def spawn(body) = Guest.new(&body).tap {|guest| @guests << guest }

      def run_one = resume_if(@guests.find(&:runnable?), nil)

      # The poll floor (ADR-0020): every parked guest is asked, because a sibling
      # that just ran may be exactly what made the answer true.
      def rouse_one(now:) = resume_if(parked.find {|guest| guest.wait.due?(now:) }, :proceed)

      def parked = @guests.select(&:parked?)

      # Nobody is left who could change anything: every parked guest is resumed
      # with the verdict its own wake earns, so its drive returns and its journey
      # comes to rest on its registers. Answers whether there was anyone to send.
      def unwind(&)
        roused = parked
        roused.each {|guest| resume(guest, yield(guest)) }
        roused.any?
      end

      def check_out = @guests.delete_if(&:done?)

      private

      # :reek:ControlParameter — resuming or not is the answer this returns.
      def resume_if(guest, verdict)
        return false unless guest

        resume(guest, verdict)
        true
      end

      def resume(guest, verdict)
        @current = guest
        guest.resume(verdict)
      ensure
        @current = nil
      end
    end
  end
end
