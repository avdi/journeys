# frozen_string_literal: true

module Journeys
  module Journey
    # One ask of a `transact` (ADR-0041): an effect whose receipt the journey
    # reads, answered once per address for the life of the run. It meets the
    # checks every handover meets before it leaves, then either replays the
    # receipt recorded for its address or hands the effect over, checks what
    # it answered against its `as:` (or `to:`), and records it beside the time.
    #
    # The address is the docket's `unique_by:`, or the name alone without one,
    # and only this run's own ledger is read, as `unique_by:` elision reads it.
    # The guarantee is the ledger's: the ledger reaches the row at the stage
    # boundary, so an effect that lands and then loses its process before that
    # save is asked again when the run is reloaded.
    #
    # Nothing it notifies carries the answer.
    class TransactHandover < Handover
      # An enactor that answers `for_transact` decides how a transact is
      # answered (the bench answers one from a spec's `provide`); any other
      # delivers it as an enactment, whose action's value is the answer.
      # :reek:ManualDispatch — opting into the transact protocol is the seam's
      # own contract, as `for_effect` is.
      # :reek:LongParameterList — the enactor protocol's own arguments.
      def self.deliver(enactor, effect, args, kwargs, action)
        return enactor.for_transact(effect, args, kwargs, action) if enactor.respond_to?(:for_transact)

        super
      end

      def transact
        refuse_undeclared!
        entry = admitted_entry
        refuse_unaddressed!(entry)
        ledger.left?(@key, entry) ? replay(entry) : hand_over(entry)
      end

      # Every receipt this run recorded under the name, decoded by its type,
      # read as a replay reads one: never the previous leg's, and a recorded
      # receipt that no longer reads back as its type is refused.
      def recorded_answers
        refuse_undeclared!
        ledger.answers_under(@key).map do |data|
          read_back(data) || refuse_unreadable!
        end
      end

      private

      # A name the class never declared may be asked inline, with its action
      # as the block and its answer's type as `as:`; the ask is then its own
      # declaration, with no docket, so it is addressed by the name alone.
      # Only `as:` is read here, since `to:` is a common payload keyword.
      def declaration = @declaration ||= inline_declaration || super

      def inline_declaration
        return unless @action && @kwargs.key?(:as) && !declarations.declares_enactment?(@key)

        type = @kwargs[:as]
        @kwargs = @kwargs.except(:as)
        EnactmentDeclaration.handed_over(@key, by: @journey.class).with(answer: inline_answer(type))
      end

      # A type no receipt may have is misuse at the call site, never a snag
      # to retry.
      def inline_answer(type)
        TransactAnswer.for(type, name: @key, spelling: :as)
      rescue ArgumentError => error
        raise StageError, "#{refusal}: #{error.message}"
      end

      def answer_type = declaration.answer

      def hand_over(entry)
        watch = action_watch
        answer = hand_to_enactor(entry, watch)
        record_answer(entry, answer)
        notify_enacted(watch)
        answer
      end

      def refuse_undeclared!
        return if declaration.transact?

        raise StageError, "#{refusal}: no transact declares #{@key.inspect}; declare it with " \
                          "`transact def #{@key}!(…)` and an as: (or to:) naming its answer, " \
                          "or ask it inline with a block and an as:"
      end

      # Without a payload a `unique_by:` transact has no address of its own,
      # and answering it by name would mix the two levels under one name.
      # :reek:NilCheck — a nil entry is an ask with no address of its own.
      def refuse_unaddressed!(entry)
        return unless entry.nil? && declaration.unique_by

        raise StageError,
              "#{refusal}: it is addressed by unique_by:, and this ask carried no payload to address it"
      end

      def replay(entry)
        answer = recorded_answer(entry)
        @journey.journey_notify(:transact_replayed, effect: @key, discriminator: entry)
        answer
      end

      # A handover the ledger holds with no answer is never repeated, since
      # repeating it is the harm a transact exists to prevent: it left as an
      # enactment before this name was a transact, or its answer was refused.
      # A recorded answer is checked again as it comes back, since the row
      # it was read from is outside this process.
      def recorded_answer(entry)
        unless ledger.answered?(@key, entry)
          refuse_unanswerable!(entry, :no_answer_recorded,
                               "handed over with no answer recorded, so there is none to return")
        end

        read_back(ledger.answer(@key, entry)) ||
          refuse_unanswerable!(entry, :recorded_answer_unreadable,
                               "its recorded answer is not #{answer_type.describe}")
      end

      # A recorded answer as its type reads it back, or nil where it no
      # longer does; no admitted answer is nil.
      def read_back(data)
        answer = answer_type.decode(data)
        answer if answer_type.admits?(answer)
      end

      def refuse_unreadable!
        raise UnanswerableTransact.new("#{refusal}: a recorded answer is not #{answer_type.describe}",
                                       transact: @key, refusal: :recorded_answer_unreadable)
      end

      # A refused answer still records the handover, so the next ask, after
      # a retry or a reload, meets `recorded_answer`'s refusal rather than
      # repeating the effect. Nothing notifies `:effect_enacted` for it: the
      # snag is what reports it.
      def record_answer(entry, answer)
        admitted = answer_type.admits?(answer)
        ledger.record_answered(@key, entry, answer: (answer_type.encode(answer) if admitted), at: now)
        refuse_answer!(answer, entry) unless admitted
      end

      # The class of a refused answer is named, never its value.
      def refuse_answer!(answer, entry)
        refuse_unanswerable!(entry, :answer_refused,
                             "answered #{answer.class}, which is not #{answer_type.describe}; " \
                             "the handover is recorded with no answer")
      end

      # Every refusal says the handover is not repeated, which is the point.
      def refuse_unanswerable!(entry, kind, why)
        message = "#{refusal} at #{address(entry)}: #{why}, so it is not handed over again"
        raise UnanswerableTransact.new(message, transact: @key, refusal: kind)
      end

      def address(entry) = declaration.address(entry).reported

      def refusal = "transact #{@key.inspect} for #{Journey.class_label(@journey.class)}"
    end
  end
end
