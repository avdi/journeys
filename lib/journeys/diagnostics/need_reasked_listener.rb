# frozen_string_literal: true

module Journeys
  module Journey
    module Diagnostics
      # Ask once (ADR-0038): within one stage attempt a need address resolves
      # at most once. The attempt counts its own asks, every rung alike, and
      # hands the count to `need_resolved`, so this listener keeps nothing
      # between events: it speaks when an address reaches its second
      # resolution, once per address per attempt. A retry or a resume is a new
      # attempt and asks again. A fresh ask's minted address never repeats.
      #
      # The complaint comes after the second resolution has run, so it names
      # the mistake; it does not undo a paid call.
      #
      # It prints the address as `Address#reported` does: a String instance is
      # described by its length, and an Integer instance is printed as written
      # (`label[4711]`). An Integer instance is a domain id, never content.
      # The finding's subject is the address's declared name alone, so every
      # instance re-asked is one fingerprint.
      class NeedReaskedListener
        REASK_COUNT = 2

        def initialize(mode: :warn) = @mode = mode

        # :reek:ControlParameter — a listener is handed every event and answers
        # for one, which is the protocol rather than a branch on a flag.
        def call(event, journey, **payload)
          return unless event == :need_resolved && payload[:attempt_ask_count] == REASK_COUNT

          address = payload[:address]
          finding = Finding.of(journey, diagnostic: :need_reasked, need: address.name,
                                        message: reask_message(journey, address))
          Diagnostics.complain(finding, mode: @mode)
        end

        private

        def reask_message(journey, address)
          "#{Journey.class_label(journey.class)} asked #{address.reported} twice " \
            "in one attempt at #{journey.journey_cursor.inspect} — name each ask " \
            "need(#{address.name.inspect}, id), assign the first answer to a local, " \
            "or declare it fresh: true for a read that must be live every time"
        end
      end
    end
  end
end
