# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # Which of a journal's crossings a reader asked for: a kind, or every
      # kind when nil, and a key that is an address or a plain name.
      #
      # A bare address matches every instance of its name, an instanced one
      # that instance (`Address#covers?`); `exact:` asks for that very
      # address, so a bare one matches only bare crossings. A plain name
      # (a Symbol, or a String such as `"tally.reported"`) is compared as
      # given, without the address grammar, because stage, checkpoint,
      # excursion and companion keys share the journal; it matches every
      # instance too. A need's or an enactment's written String is turned
      # into an address by the journal's need and enactment readers before
      # it gets here.
      #
      # :reek:NilCheck — a nil kind or key asks for every crossing, and a nil
      # instance is a bare one.
      # :reek:BooleanParameter — `exact:` is the reader's own question.
      class CrossingQuery
        def initialize(kind:, key:, exact:)
          @kind = kind
          @key = key
          @exact = exact
        end

        def admits?(crossing) = kind_matches?(crossing) && key_matches?(crossing)

        private

        def kind_matches?(crossing) = @kind.nil? || crossing.kind == @kind

        def key_matches?(crossing)
          case @key
          when nil then true
          when Address then address_matches?(crossing)
          else crossing.name == @key.to_sym && (!@exact || crossing.instance.nil?)
          end
        end

        def address_matches?(crossing) = @exact ? @key.matches_exactly?(crossing) : @key.covers?(crossing)
      end
    end
  end
end
