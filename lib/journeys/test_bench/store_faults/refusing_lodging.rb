# frozen_string_literal: true

require "delegate"

module Journeys
  module Journey
    class TestBench
      class StoreFaults
        # One run's lodging, refusing the writes its example scripted before
        # the lodging below touches its row or store, so the run in hand
        # keeps its in-memory outcome and storage stays at the boundary it
        # last reached. A run with no id is making its first write, its
        # lodging write; every later `write` is a boundary write; and
        # `write_without_members` is its ending. `claim_current`, `lodged_at`
        # and `inspect` are forwarded untouched.
        #
        # It remembers the stage on disk: the stage this lodging last wrote,
        # or restored the run at. A refused write leaves it where it was.
        class RefusingLodging < SimpleDelegator
          def initialize(lodging, journey:, haven:, faults:, on_disk:)
            super(lodging)
            @journey = journey
            @haven = haven
            @faults = faults
            @on_disk = on_disk
          end

          def write = landing { refusable(written_kind) { __getobj__.write } }

          def write_isolated = landing { refusable(written_kind) { __getobj__.write_isolated } }

          def write_without_members = landing { refusable_ending { __getobj__.write_without_members } }

          private

          def written_kind = @journey.id ? :boundary : :lodging

          def landing = yield.tap { @on_disk = @journey.journey_cursor }

          # Raised with no cause, since a write is refused inside the rescue
          # that recorded a snag or a failure as readily as anywhere else.
          def refusable(kind)
            refusal = scripted(kind)
            raise refusal, cause: nil if refusal

            yield
          end

          # Every haven's ending clears the run's in-flight fields on the run
          # in hand before its store can refuse, so a refused ending does too.
          def refusable_ending
            refusal = scripted(:ending)
            if refusal
              @journey.journey_clear_in_flight_fields
              raise refusal, cause: nil
            end

            yield
          end

          def scripted(kind)
            journey = @journey
            @faults.scripted_refusal(Write.new(journey:, kind:, stage: @on_disk, into: journey.journey_cursor,
                                               haven: @haven))
          end
        end
      end
    end
  end
end
