# frozen_string_literal: true

module RuboCop
  module Cop
    module Journey
      class UndeclaredWorldRead < Base
        # The cop's configuration, read once: the read verbs, the constants
        # that are not records, the held allowances, and the journey modules
        # and superclasses `Journey/ImplicitWorld` is configured with. Every
        # list adds to the built-in one. A configuration the cop cannot read
        # raises, naming the entry to fix.
        # :reek:TooManyConstants — each list is a built-in default a configuration adds to.
        class Settings
          CATEGORIES = %w[Companions Records].freeze

          RELATION_VERBS = %w[where find find_by find_by! exists? pluck pick ids maximum minimum
                              average count sum first last to_a].freeze

          # The query verbs of the ports a companion stands behind: the note
          # repository, the audio store, the reconciliation store.
          PORT_VERBS = %w[including_drafts dismissed of_type starting_after due_before
                          pertinent_until_before in_flight_for untouched_since
                          opened_by read fetch prefetch dates_for].freeze

          # Constants that answer these verbs from memory, whose reads
          # `Journey/ImplicitWorld` reports as telltales, or (`Record`) that
          # name the journey's own row.
          NOT_RECORDS = %w[Array Hash Set Struct Data Range Enumerator Enumerable Comparable Dir File IO
                           Time Date DateTime Process Thread Fiber Kernel Regexp String Symbol Integer
                           Float Rational Complex Module Class Object ObjectSpace Rails Random
                           SecureRandom ActiveSupport::TimeZone Record].freeze

          NAME = /\A[a-z_]\w*[!?]?\z/
          CONSTANT_NAME = /\A[A-Z]\w*(::[A-Z]\w*)*\z/

          ERRORS = {
            not_a_method:
              "Journey/UndeclaredWorldRead: `%<entry>s` in ReadVerbs is not a method name.",
            not_a_constant:
              "Journey/UndeclaredWorldRead: `%<entry>s` in NotRecords is not a constant name."
          }.freeze

          attr_reader :record_verbs, :companion_verbs, :not_records,
                      :allowances, :journey_modules, :journey_superclasses

          def initialize(cop_config, journey_config:)
            added = names("ReadVerbs", cop_config, [], NAME, :not_a_method)
            @record_verbs = RELATION_VERBS | added
            @companion_verbs = @record_verbs | PORT_VERBS
            @not_records = names("NotRecords", cop_config, NOT_RECORDS, CONSTANT_NAME, :not_a_constant)
            @allowances = Held::Allowances.new(cop_config["Held"], cop_name: "Journey/UndeclaredWorldRead",
                                                                   categories: CATEGORIES)
            roster = ImplicitWorld::Settings.new(journey_config)
            @journey_modules = roster.journey_modules
            @journey_superclasses = roster.journey_superclasses
          end

          private

          def names(key, cop_config, defaults, pattern, refusal)
            added = Array(cop_config[key]).map(&:to_s)
            stray = added.find { !pattern.match?(_1) } and
              raise Held::Unreadable, ERRORS.fetch(refusal) % {entry: stray}
            defaults | added
          end
        end
      end
    end
  end
end
