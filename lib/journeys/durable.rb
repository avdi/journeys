# frozen_string_literal: true

require "journeys/journey"
require "journeys/persistence_listener"
require "journeys/haven"
require "journeys/haven_registry"
require "journeys/memory_haven"

module Journeys
  module Journey
    # A journey that outlives the process it runs in (ADR-0034). It declares all
    # of its durable state — registers and members as every journey does, plus
    # `field`s — and a haven registered for its class maps that state to a row
    # or record (ADR-0033). The journey never holds the layer's objects and
    # answers no queries; it is built with `new`, restored with `find`, and
    # written by its lodging whenever its scribe sees an outcome.
    #
    # Nothing here knows a data-access layer, or Rails.
    module Durable
      include Journey

      # What the run's ending does to a field — the one piece of field metadata
      # the framework itself reads: clear what lived only while the run could
      # resume (ADR-0008), or keep it.
      ENDINGS = %i[clear keep].freeze

      # A declared field: its name, its default, whether a new run must be given
      # it, and its metadata — `ending:`, and whatever else the haven persisting
      # its class reads (a retention model, say). Metadata no layer of the haven
      # reads is refused when the class is admitted.
      # :reek:BooleanParameter — `required:` is a word of the declaration.
      Field = Data.define(:name, :default, :required, :meta) do
        def initialize(name:, default: nil, required: false, meta: {})
          ending = meta.fetch(:ending, :keep)
          unless ENDINGS.include?(ending)
            raise ArgumentError,
                  "#{name}: ending: must be one of #{ENDINGS.join(", ")}, not #{ending.inspect}"
          end

          super
        end

        def cleared_at_ending? = meta[:ending] == :clear

        # A default is the journey's own copy, so one run appending to it never
        # reaches the next run's.
        def initial_value = default.dup
      end

      # One durable class's own field declarations: refused on anything but the
      # declaring journey, refused over a name the class already answers, and
      # read together with its ancestors'.
      class FieldDeclarations
        def initialize(klass)
          @klass = klass
          @own = {}
        end

        def all = (@klass.journey_durable_parent&.journey_fields || {}).merge(@own)

        def declare(names, default:, required:, meta:)
          refuse_below_declarer(names)
          names.each do |name|
            refuse_clobbering(name)
            @own[name] = Field.new(name:, default:, required:, meta:)
            define_accessors(@own[name])
          end
        end

        private

        # A family declares its durable state once, on its declaring journey: a
        # subclass's field would be written to storage nobody checked it
        # against.
        def refuse_below_declarer(names)
          declarer = @klass.journey_declarer
          return if declarer.equal?(@klass)

          raise ConfigurationError,
                "#{Journey.class_label(@klass)} cannot declare #{names.join(", ")}: fields are declared " \
                "on #{Journey.class_label(declarer)}, its declaring journey"
        end

        # A field takes no name the class already answers — a register, a
        # stage, a method, or a field declared once already (ADR-0007).
        def refuse_clobbering(name)
          fabricator = @klass.journey_fabricator
          return unless fabricator.defines?(name) || fabricator.defines?(:"#{name}=")

          raise ConfigurationError,
                "#{Journey.class_label(@klass)} already answers #{name}; a field cannot take it"
        end

        def define_accessors(declared)
          @klass.journey_defining_field { define_reader_and_writer(declared) }
        end

        def define_reader_and_writer(declared)
          name = declared.name
          ivar = :"@#{name}"
          @klass.define_method(name) do
            next instance_variable_get(ivar) if instance_variable_defined?(ivar)

            instance_variable_set(ivar, declared.initial_value)
          end
          @klass.define_method(:"#{name}=") {|value| instance_variable_set(ivar, value) }
        end
      end

      def self.included(base)
        super
        equip(base) if base.is_a?(Class)
      end

      # Journey's inclusion hook fired for this module, not for the class it is
      # on its way to, so a class taking it — directly, or through a module
      # that includes it — is handed the DSL here, and put on the atlas here:
      # extending it with these class methods fires their own `extended`, not
      # the base DSL's, which is where every other journey class is recorded.
      def self.equip(klass)
        klass.extend(ClassMethods)
        Journey.atlas << klass
      end

      module ClassMethods
        # Below these, however a class came by either: a Concern that includes
        # this module extends a class with these methods before its own
        # `included` block runs, and whatever is extended afterwards would
        # otherwise sit above them.
        include Journey::ClassMethods

        # Durable state the journey writes and its haven maps to storage. Any
        # keyword beyond `default:` and `required:` is metadata: `ending:`
        # (`:clear` for what lived only in flight), and otherwise a key naming
        # the capability of the class's haven that reads it (`erasure:` is
        # read by `haven.feature(:erasure)`).
        # :reek:BooleanParameter — `required:` is a word of the declaration.
        def field(*names, default: nil, required: false, **meta)
          journey_field_declarations.declare(names, default:, required:, meta:)
        end

        def journey_fields = journey_field_declarations.all

        # The class that declared how this family is persisted: the first
        # durable class in its ancestry. Its subclasses — segments among them —
        # share its identity and its haven.
        def journey_declarer = journey_durable_parent&.journey_declarer || self

        def journey_durable_parent = (superclass if superclass.include?(Durable))

        # The fields every capability the fields name masks, and those the
        # ending clears — asked of the registered haven without admitting the
        # class, so showing a record never writes or audits.
        # :reek:ManualDispatch — a capability may or may not mask.
        def journey_masked_fields
          haven = Journey.havens.for(self)
          cleared = journey_carried_in_flight.map(&:to_sym)
          masking = journey_capabilities.filter_map {
            haven.feature(_1)
          }.select { _1.respond_to?(:masked_fields) }
          cleared | masking.flat_map { _1.masked_fields(self) }
        end

        # The fields that live only while the run can resume, which every
        # ending clears (`ending: :clear`), by name.
        def journey_carried_in_flight
          journey_fields.values.select(&:cleared_at_ending?).map {
            _1.name.to_s
          }
        end

        # The capability names the fields' metadata carries: every key but the
        # framework's own `ending:`.
        def journey_capabilities = journey_fields.values.flat_map { _1.meta.keys }.uniq - [:ending]

        # Public machinery for `FieldDeclarations`: a method defined inside the
        # block is a field's own accessor; one defined anywhere else over a
        # field's name is refused.
        def journey_defining_field
          @journey_defining_field = true
          yield
        ensure
          @journey_defining_field = false
        end

        def method_added(name)
          super
          return if @journey_defining_field

          field = name.to_s.delete_suffix("=").to_sym
          return unless journey_fields.key?(field)

          raise ConfigurationError,
                "#{Journey.class_label(self)} declares #{field} as a field; #{name} cannot be defined over it"
        end

        # The haven registered for this class, having admitted it: every layer
        # of the haven has checked the class can be persisted, and every piece
        # of field metadata is one some layer reads.
        def journey_haven
          haven = Journey.havens.for(self)
          journey_admit(haven) unless @journey_admitted_by.equal?(haven)
          haven
        end

        # Undeclared fields are refused rather than dropped, a required one
        # left out is refused, and the haven is looked up before the run
        # exists, so a class nobody gave a haven fails here rather than at its
        # first write.
        def new(**fields)
          journey_refuse_fields(fields)
          journey_haven
          super().tap {|journey| journey.journey_assign_fields(fields) }
        end

        # Restore by identity: the only road from storage back to a run.
        def find(id) = journey_haven.restore(self, id)

        # The rows its haven keeps the family's runs in (the `:rows` capability).
        def journey_rows = journey_haven.feature(:rows) || super

        # The column write that ends a run of the family nothing can load,
        # through its haven, for a family whose runs are rows. Answers how many
        # rows it ended.
        def journey_end_unloadable(id, reason:, untouched_since: nil)
          journey_require_rows
          journey_haven.end_unloadable(journey_declarer, id, reason:, untouched_since:)
        end

        # Erases what `owner`'s runs of the family say about them, through its
        # haven's erasure, for a family whose runs are rows.
        def journey_erase(owner:, at:)
          journey_require_rows
          journey_erasure.erase(journey_declarer, owner:, at:)
        end

        # A member's wire form carries neither a run's id nor its fields, so a
        # parent holding a durable child by value would lodge it afresh — a second
        # row for the same run. A parent holds a durable child by its id and
        # restores it with `find`.
        def from_journey_snapshot(_data) = raise(ConfigurationError, journey_by_value_refusal)

        # An unlodged copy in memory, for a reader that never writes it (the
        # snapshot round-trip diagnostic): detached, so writing it is refused
        # rather than lodging a second run.
        def from_snapshot(snap) = super.tap(&:journey_detach)

        # A waypoint parks a durable run the way storage would hold one: built
        # with its fields, positioned, written through its lodging, and found
        # back — so a parked run has proved the round trip its next stage
        # depends on (ADR-0028).
        # :reek:FeatureEnvy — assembling the waypoint's state is the whole job.
        def journey_park(waypoint, stage)
          run = new(**waypoint.attributes.transform_keys(&:to_sym))
          run.journey_restore_snapshot(
            Snapshot.new(cursor: stage, log: waypoint.log_through(run.itinerary, stage),
                         error: waypoint.error, failed: waypoint.failed, members: waypoint.members)
          )
          run.journey_lodging.write
          find(run.id)
        end

        def journey_by_value_refusal
          "#{Journey.class_label(self)} is durable: hold its id as a member and restore it with find"
        end

        private

        def journey_field_declarations = @journey_field_declarations ||= FieldDeclarations.new(self)

        # Raises `StoreError` for a family whose haven keeps no rows, before
        # anything is asked of the haven.
        def journey_require_rows = journey_rows

        def journey_erasure
          journey_haven.feature(:erasure) ||
            raise(StoreError, "#{Journey.class_label(journey_declarer)} has no erasure capability")
        end

        # Admitted by every capability its fields name, and by the haven
        # storing its runs. Remembered only once it succeeds.
        # :reek:ManualDispatch — a capability may or may not have field rules.
        def journey_admit(haven)
          journey_refuse_members_below_declarer
          unread = journey_capabilities.reject { haven.feature?(_1) }
          if unread.any?
            raise ConfigurationError, "#{Journey.class_label(self)}'s fields carry metadata its haven does " \
                                      "not read: #{unread.join(", ")}"
          end

          journey_capabilities.map { haven.feature(_1) }.select { _1.respond_to?(:admit_fields) }
            .each { _1.admit_fields(self) }
          haven.admit(self)
          @journey_admitted_by = haven
        end

        # A family persists what its declaring journey declares: a subclass's
        # own persisted member would be written to storage nobody claimed for
        # it. A member that never persists is the subclass's own business.
        def journey_refuse_members_below_declarer
          declarer = journey_declarer
          return if declarer.equal?(self)

          persisted = journey_snapshot_members.select {|_name, member| member.persist? }.keys
          own = persisted - declarer.journey_snapshot_members.keys
          return if own.empty?

          raise ConfigurationError,
                "#{Journey.class_label(self)} cannot persist #{own.join(", ")}: persisted members are " \
                "declared on #{Journey.class_label(declarer)}, its declaring journey"
        end

        # :reek:NilCheck — a required field given as nil is not given.
        def journey_refuse_fields(fields)
          declared = journey_fields
          given = fields.keys
          undeclared = given - declared.keys
          raise ArgumentError, "#{name} declares no field #{undeclared.join(", ")}" if undeclared.any?

          missing = declared.values.select(&:required).map(&:name).select { fields[_1].nil? }
          raise ArgumentError, "#{name} requires #{missing.join(", ")}" if missing.any?
        end
      end

      # The key its haven gave it at its first write; nil until then.
      attr_reader :id

      # Public machinery on the `journey_do_stage` precedent: a haven names the
      # run it wrote, and lodges the one it restores.
      def journey_assign_id(id) = @id = id

      def journey_lodge_in(lodging) = @journey_lodging = lodging

      # Identity is what persistence contributes, so a report, an event and a
      # refusal all name the stored run a reader can go and look at. An unsaved
      # run has none to name.
      def journey_identity = id ? super.merge(journey_id: id) : super

      def journey_lodging
        return @journey_lodging if @journey_lodging

        klass = self.class
        if @journey_detached
          raise ConfigurationError, "#{Journey.class_label(klass)} rebuilt from a snapshot is a copy, " \
                                    "never written; restore the run with find"
        end

        @journey_lodging = klass.journey_haven.lodge(self)
      end

      # Marks a copy rebuilt from a snapshot, which has no stored run to write.
      def journey_detach = @journey_detached = true

      # True for a run read back from storage rather than built up in this
      # process, so a stage can divert to re-derive what only lived in flight.
      def journey_restored? = @journey_restored == true

      # rubocop:disable Rails/IndexWith -- lib/journey stays free of ActiveSupport
      def journey_field_values = self.class.journey_fields.keys.to_h {|name| [name, public_send(name)] }
      # rubocop:enable Rails/IndexWith

      # Public machinery for havens: a run read back from storage, restored in
      # a fixed order — named, lodged and marked restored, then its fields,
      # then its registers and members.
      def journey_restore_from(id:, fields:, snapshot:, lodging:)
        journey_assign_id(id)
        journey_lodge_in(lodging)
        @journey_restored = true
        journey_assign_fields(fields)
        journey_restore_snapshot(snapshot)
      end

      # Public machinery for havens: what an ending leaves of the fields that
      # lived only in flight, on the run in hand as well as in storage.
      def journey_clear_in_flight_fields
        self.class.journey_fields.each_value do |declared|
          public_send(:"#{declared.name}=", declared.initial_value) if declared.cleared_at_ending?
        end
      end

      def journey_assign_fields(values)
        values.each {|name, value| public_send(:"#{name}=", value) }
      end

      # The scribe writes through the run's lodging as it stands at each
      # outcome (ADR-0010), so a run is written exactly where its haven says,
      # and only at a boundary.
      def journey_audience
        @journey_audience ||= Audience.new(journey: self, scribe: PersistenceListener.new)
      end

      # Written first, because a strategy that enqueues needs an id to enqueue.
      def launch
        journey_lodging.write
        super
      end

      # A durable run is never a parent's member by value; see `from_journey_snapshot`.
      def to_journey_snapshot = raise(ConfigurationError, self.class.journey_by_value_refusal)

      # A saved run is the same run however many objects hold it; an unsaved
      # one is only itself.
      def ==(other)
        return equal?(other) unless id

        other.is_a?(Durable) && other.class.journey_declarer == self.class.journey_declarer && other.id == id
      end
      alias eql? ==

      def hash = id ? [self.class.journey_declarer, id].hash : super

      # Class, id and where it stands — never the instance variables its
      # in-flight members live in.
      def inspect
        "#<#{Journey.class_label(self.class)} id: #{id.inspect}, stage: #{journey_cursor.inspect}>"
      end

      def pretty_print(printer) = printer.text(inspect)
    end
  end
end
