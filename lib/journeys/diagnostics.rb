# frozen_string_literal: true

require "journeys/repeat_throttle"
require "journeys/diagnostics/finding"
require "journeys/diagnostics/effect_wrote_state_listener"
require "journeys/diagnostics/need_reasked_listener"
require "journeys/diagnostics/shadowed_need_listener"
require "journeys/diagnostics/undeclared_edge_listener"
require "journeys/diagnostics/unheld_waiting_child_listener"
require "journeys/diagnostics/unheld_state_listener"

module Journeys
  module Journey
    # The diagnostics registry and the postures built out of it (ADR-0011): a
    # **diagnostic** is a listener with an opinion, and a **posture** is the
    # named bundle a host wears. Class declarations (`charter`, `guaranteed:`)
    # are not diagnostics — they are always-on for the class that chose them —
    # and neither is a harness substitution such as a raise-on-unprovided
    # provisioner.
    #
    # A host wears one by deriving: `Outfit#with(diagnostics: :strict)`, or
    # `Journey.default_diagnostics = :development` once at boot. Every posture
    # hands out **fresh** listener instances, because a diagnostic that counts
    # (the step cap) would otherwise carry one run's tally into the next.
    #
    # The three modes are the whole of what `mode:` means. `:raise` raises a
    # `Complaint`, which is in the `StageError` family so no snag path can
    # relabel a diagnostic as the business going wrong. `:warn` reports every
    # `Finding` through `Diagnostics.report` and returns, so an opinion never
    # decides an outcome. `:tally` reports the same way, but only as often as
    # `Diagnostics.throttle` releases a repeat of the finding's fingerprint
    # (ADR-0043), so a defect on a hot path costs the log a handful of lines.
    module Diagnostics
      # A diagnostic that was told to raise. `StageError` family for the reason
      # every member of that family is there: what it reports is misuse of the
      # machinery, and a stage body's `rescue StandardError` has no business
      # turning it into a snag.
      class Complaint < StageError
        attr_reader :finding

        def initialize(finding)
          @finding = finding
          super(finding.to_s)
        end
      end

      # The posture that wears whatever is on the registry when it is worn, so a
      # host registering a diagnostic of its own gets it under `:strict` without
      # re-declaring the posture.
      ALL = :all

      Posture = Data.define(:listeners, :mode)

      # The funnel a `:warn` or `:tally` diagnostic reports a `Finding`
      # through, injectable because the framework has no facade to reach for
      # (ADR-0023). A host swaps in its own error reporter; the default says
      # the finding on stderr.
      DEFAULT_REPORT = ->(finding) { Kernel.warn(finding.to_s) }

      def self.registry = @registry ||= {}

      def self.register(name, klass) = registry[name] = klass

      def self.postures = @postures ||= {}

      def self.posture(name, listeners, mode:)
        postures[name] = Posture.new(listeners:, mode:)
      end

      # Fresh instances, every time, each told the posture's mode.
      def self.listeners_for(name)
        worn = postures.fetch(name) { raise ArgumentError, unknown_posture(name) }
        worn_listener_names(worn).map { registry.fetch(_1).new(mode: worn.mode) }
      end

      def self.report = @report ||= DEFAULT_REPORT

      def self.report=(callable)
        @report = callable
      end

      # Reports to `sink` for the length of the block, and to whatever reported
      # before once it ends, however it ends.
      def self.reporting_to(sink)
        standing = report
        self.report = sink
        yield
      ensure
        self.report = standing
      end

      # The tally a `:tally` posture counts repeats in: one per process, since
      # a posture's listeners are fresh to every outfit that wears it and a
      # fingerprint's repeats span them all. Flushed at exit, by fingerprint.
      def self.throttle = @throttle ||= RepeatThrottle.new.flush_at_exit

      class << self
        attr_writer :throttle
      end

      # Tallies in `tally` for the length of the block, and in whatever
      # tallied before once it ends, however it ends.
      def self.throttling_with(tally)
        standing = throttle
        self.throttle = tally
        yield
      ensure
        self.throttle = standing
      end

      # Where a diagnostic's finding goes, and the only place the modes are
      # told apart.
      # :reek:ControlParameter — the mode is the posture's decision, carried to
      # the one place that acts on it.
      def self.complain(finding, mode:)
        case mode
        when :raise then raise Complaint, finding
        when :tally then tally(finding)
        else report.call(finding)
        end
      end

      # A first occurrence is released with nothing suppressed, so it reports
      # with zero.
      private_class_method def self.tally(finding)
        throttle.report(finding.key) {|suppressed| report.call(finding.with(suppressed: suppressed.to_i)) }
      end

      private_class_method def self.worn_listener_names(worn)
        named = worn.listeners
        named == ALL ? registry.keys : named
      end

      private_class_method def self.unknown_posture(name)
        "unknown diagnostic posture #{name.inspect}; known postures are " \
          "#{postures.keys.map(&:inspect).join(', ')}"
      end

      # Registry order is notification order under `ALL`.
      register :step_cap,          StepCapListener
      register :no_shadowed_needs, ShadowedNeedListener
      register :undeclared_edges,  UndeclaredEdgeListener
      register :need_reasked,      NeedReaskedListener
      register :effect_wrote_state, EffectWroteStateListener
      register :unheld_waiting_child, UnheldWaitingChildListener
      register :unheld_state, UnheldStateListener

      # Production checks nothing: a diagnostic costs an event handler on every
      # resolution and every handover, and says nothing an operator can act on.
      # `effect_wrote_state` costs more than that, two pictures of the journey
      # around every action, so only development and strict wear it.
      posture :production, [], mode: :warn

      # Production that wants to hear about a defect without being flooded by
      # it (ADR-0043): the diagnostics whose whole cost is an event handler,
      # tallied by fingerprint. Not `effect_wrote_state`, for its two pictures
      # per action, and not `step_cap`: worn on the process-wide outfit, its
      # count would be the whole process's stage attempts rather than one
      # run's, and a long mail loop is a legitimate production shape anyway.
      posture :guarded, %i[no_shadowed_needs undeclared_edges need_reasked unheld_waiting_child unheld_state],
              mode: :tally

      # Development gets the ones an author can fix in the file they are looking
      # at, and gets them as warnings, because a dev boot is not a place to stop
      # the world over a shadowed default.
      posture :development,
              %i[no_shadowed_needs need_reasked effect_wrote_state unheld_waiting_child unheld_state],
              mode: :warn

      # Strict is the harness's posture: everything on the registry, raising,
      # because a spec is exactly where a raise is the point.
      posture :strict, ALL, mode: :raise
    end
  end
end
