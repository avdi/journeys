# frozen_string_literal: true

module Journeys
  module Journey
    # The codec over a journey's declared snapshot members (ADR-0025): both ladders,
    # and the rules for choosing a rung.
    #
    # The journey keeps what is genuinely its own — assembling its registers into
    # a `Snapshot` and writing them back on restore. What it does not need to
    # know is *how* a member becomes data and comes back, which is five rungs in
    # each direction keyed by that member's declared options. That is this
    # object, holding the journey it captures from and restores into.
    #
    # Rung order is the design's, unchanged (ADR-0008): a custom hook on the journey
    # wins, then an explicit `capture:`/`restore:` lambda, then the member's
    # archetype, then the generic value handling.
    class Snapshotter
      def initialize(journey:) = @journey = journey

      # Members declared `persist: false` are omitted outright: their values (raw
      # raw audio, full transcripts) exist in flight only and never leave
      # the live object through any snapshot.
      def captured_members
        declared_members.filter_map {|name, member|
          [name, capture_member(name, member)] if member.persist?
        }.to_h
      end

      # :reek:ManualDispatch — the custom-hook rung is a capability probe.
      def capture_member(name, member)
        value = @journey.instance_variable_get(:"@#{name}")
        custom = :"capture_#{name}_snapshot"
        return @journey.__send__(custom, value) if @journey.respond_to?(custom, true)

        capture = member.capture
        return capture.call(value) if capture

        archetype = member_archetype(member)
        archetype ? archetype.to_data(value) : capture_value(value)
      end

      # :reek:ManualDispatch — the custom-hook rung is a capability probe.
      def restore_member(name, data)
        member = declared_members.fetch(name) { SnapshotMember.new(name:) }
        custom  = :"restore_#{name}_snapshot"
        return @journey.__send__(custom, data) if @journey.respond_to?(custom, true)

        restore = member.restore
        return restore.call(data) if restore

        archetype = member_archetype(member)
        archetype ? archetype.from_data(data) : restore_by_class(member.class_spec, data)
      end

      # Also the error register's rung: an error may be an Exception, a domain
      # value, or a bare Symbol, and a snapshot has to carry whichever it is.
      # :reek:ManualDispatch
      def capture_value(value)
        if    value.respond_to?(:to_journey_snapshot) then value.to_journey_snapshot
        elsif value.respond_to?(:serializable_hash)   then value.serializable_hash
        elsif value.respond_to?(:as_json)             then value.as_json
        elsif value.respond_to?(:marshal_dump)        then value.marshal_dump
        else value
        end
      end

      private

      def declared_members = @journey.class.journey_snapshot_members

      # The `class:` option resolves through Archetype.for too — a Journey class
      # lands on the JourneySnapshot generic, identical to the old dedicated
      # `class:` handling.
      # :reek:FeatureEnvy — resolves the member's own archetype/class spec.
      def member_archetype(member)
        spec = member.codec_spec
        spec && Archetype(spec)
      end

      # :reek:ManualDispatch
      # :reek:NilCheck
      def restore_by_class(klass, data)
        return data if klass.nil? || data.nil?
        return klass.from_journey_snapshot(data) if klass.respond_to?(:from_journey_snapshot)

        klass.new(**data.transform_keys(&:to_sym))
      end
    end
  end
end
