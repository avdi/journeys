# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # `ticks(from: t, every: 300)` (ADR-0040): a monotonic series of
      # instants for `provide_fresh`, read by the minted instance, so the
      # first fresh ask reads `from` and each later one `every` after the
      # last. `every` is whatever `from` adds: Numeric seconds onto a `Time`,
      # or a duration where `from` adds one.
      Ticks = Data.define(:from, :every) do
        def at(nth) = from + (every * (nth - 1))

        def to_proc = method(:at).to_proc
      end
    end
  end
end
