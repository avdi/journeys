# frozen_string_literal: true

require "json"

module Journeys
  module Journey
    # What one action wrote to its journey (ADR-0041): the names of the state
    # that differs between just before the action ran and just after. A
    # handover makes one when somebody watches actions, hands the enactor
    # `around(action)` in place of the action, and puts `payload` on
    # `:effect_enacted`. An action the enactor never runs touched nothing,
    # and one that raises fires no event to report it.
    #
    # Three kinds of state, each compared the way its writes show:
    #
    # - a persisted **snapshot member**, by its serialized data form, so a
    #   member mutated in place (`@runs << run`, `@seen.delete(id)`) shows as
    #   well as one reassigned;
    # - a **field**, the same way, an unset field reading as its declared
    #   initial value, because a field's reader sets its ivar on first read
    #   and reading is not writing;
    # - **any other ivar**, a `persist: false` member included, by identity:
    #   one assigned, one that comes into being (a memo first filled inside
    #   the action included) and one removed. One mutated in place goes
    #   unseen, since it has no data form to compare.
    #
    # Two kinds of ivar are never the action's: the framework's own registers
    # (`@journey_*`), and a need's ivar, which an action reading a companion
    # fills. Names only: a value is compared and dropped, never kept or
    # reported.
    #
    # A value JSON cannot write (a NaN, a binary string) is compared by what
    # `inspect` makes of it. The cost is two pictures per action, each
    # running every member's capture hooks and serializing every member and
    # field.
    class ActionWatch
      # A handover nobody watches: the enactor gets the action itself, and
      # `:effect_enacted` says nothing of what it wrote.
      module Unwatched
        def self.around(action) = action

        NOTHING_SAID = {}.freeze

        def self.payload = NOTHING_SAID
      end

      # The journey's state at one moment: a serialized form per persisted
      # member and field, and every other ivar by the object it holds.
      Picture = Data.define(:serialized, :ivars) do
        def written_since(earlier) = reserialized(earlier) | rebound(earlier)

        private

        def reserialized(earlier) = serialized.reject {|name, form| earlier.serialized[name] == form }.keys

        def rebound(earlier)
          held = earlier.ivars
          (ivars.keys | held.keys).reject {|name|
            held.key?(name) == ivars.key?(name) && held[name].equal?(ivars[name])
          }
        end
      end

      # Takes a journey's picture.
      class Camera
        FRAMEWORK_REGISTER = /\A@journey_/

        def initialize(journey) = @journey = journey

        def picture = Picture.new(serialized:, ivars:)

        private

        def serialized
          @journey.journey_snapshotter.captured_members.merge(field_values).transform_values { serialize(_1) }
        end

        # :reek:UtilityFunction — the form is the value's own.
        def serialize(value)
          JSON.generate(value)
        rescue JSON::JSONError
          value.inspect
        end

        def field_values = declared_fields.to_h {|name, field| [name, field_value(name, field)] }

        def field_value(name, field)
          ivar = :"@#{name}"
          if @journey.instance_variable_defined?(ivar)
            @journey.instance_variable_get(ivar)
          else
            field.initial_value
          end
        end

        # Every other ivar, by name without `@`.
        def ivars
          uncompared = @journey.instance_variables - serialized_ivars - need_caches
          uncompared.grep_v(FRAMEWORK_REGISTER).to_h {|ivar|
            [ivar.to_s.delete_prefix("@").to_sym, @journey.instance_variable_get(ivar)]
          }
        end

        def need_caches = @journey.journey_declarations.needs.values.map(&:ivar_name)

        # A `persist: false` member captures to nothing, so it is compared as
        # any other ivar is.
        def serialized_ivars
          persisted = journey_class.journey_snapshot_members.select {|_name, member| member.persist? }
          (persisted.keys + declared_fields.keys).map { :"@#{_1}" }
        end

        # :reek:ManualDispatch — only a durable journey declares fields.
        def declared_fields
          @declared_fields ||= journey_class.respond_to?(:journey_fields) ? journey_class.journey_fields : {}
        end

        def journey_class = @journey.class
      end

      def initialize(journey)
        @camera = Camera.new(journey)
        @touched = [].freeze
        @unpictured = nil
      end

      # Sorted names, without `@`. An enactor that runs the action more than
      # once adds each run's writes to the last's.
      attr_reader :touched

      # The pictures are taken around the action alone, and a picture that
      # cannot be taken never fails it: the action's effect still reaches
      # the ledger, and `payload` says the watch could not see.
      def around(action)
        lambda do |*args, **kwargs, &block|
          before = picture
          answer = action.call(*args, **kwargs, &block)
          after = picture
          @touched = (@touched | after.written_since(before)).sort.freeze if before && after
          answer
        end
      end

      def payload = @unpictured ? { touched:, unpictured: @unpictured } : { touched: }

      private

      # The name of the first failure's class is kept, never its message,
      # which may quote the state it could not picture. Once a picture fails,
      # the watch says so for every later run of the action too.
      def picture
        @camera.picture
      rescue StandardError => failure
        @unpictured ||= failure.class.name
        nil
      end
    end
  end
end
