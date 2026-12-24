# frozen_string_literal: true

module Journeys
  module Journey
    module Diagnostics
      # The part of a finding every repeat of it shares, and so the key a
      # tallying posture counts it under (ADR-0043). Names only: the
      # diagnostic's registered name, a journey class label, a stage, and a
      # subject that is either a need or effect name the journey's class
      # declares or the fixed `UNDECLARED` — never an instance, never a name
      # a caller built at run time. That is what bounds how many fingerprints
      # a process can ever see by its code (diagnostics x journey classes x
      # stages x declared names) rather than by its traffic.
      #
      # Answers the `RepeatThrottle` key protocol, so a tally still pending
      # at exit is warned about by these names alone.
      Fingerprint = Data.define(:diagnostic, :journey, :stage, :subject) do
        def residual_warning(count)
          "#{named} repeated #{count} more time(s) before the process exited"
        end

        private

        def named
          where = " at #{stage}" unless stage.to_s.empty?
          about = " (#{subject})" if subject
          "#{diagnostic}: #{journey}#{where}#{about}"
        end
      end

      # What a diagnostic found, as a value rather than a sentence: the
      # fingerprint's names, plus the `message` a person reads. The message is
      # only ever said — on stderr, in a spec failure, through a host's
      # `Diagnostics.report` — and never keyed on, since it may describe an
      # instance (by its length, or an Integer id as written).
      #
      # `suppressed` is how many repeats of this fingerprint went unreported
      # before this one; only a tallying posture sets it.
      # The subject of a finding about a need or effect its journey's class
      # never declared.
      UNDECLARED = :undeclared

      Finding = Data.define(:diagnostic, :journey, :stage, :subject, :message, :suppressed) do
        # A finding about `journey` where it stands: its class label, and the
        # stage its cursor names, which throughout a stage body is the stage
        # being attempted. Its subject is the `need:` or `effect:` it names
        # when the journey's class declares that name, and `UNDECLARED`
        # otherwise: an undeclared name may have been built from what the
        # journey was handed, and it stays in the message.
        def self.of(journey, diagnostic:, message:, need: nil, effect: nil)
          declarations = journey.journey_declarations
          subject = if need then declarations.declares_need?(need) ? need : UNDECLARED
                    elsif effect then declarations.declares_enactment?(effect) ? effect : UNDECLARED
                    end
          new(diagnostic:, journey: Journey.class_label(journey.class), stage: journey.journey_cursor.to_s,
              subject:, message:)
        end

        def initialize(journey: nil, stage: nil, subject: nil, suppressed: nil, **) = super

        def key = Fingerprint.new(diagnostic:, journey:, stage:, subject:)

        def to_s = suppressed.to_i.zero? ? message : "#{message} (#{suppressed} more since last report)"
      end
    end
  end
end
