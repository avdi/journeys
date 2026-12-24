# frozen_string_literal: true

module JourneyTestBenchGroups
  # How a travelog refusal names a group, and whether it may: only while the
  # group is loaded, that is, while its top-level group is registered with
  # RSpec or is the tree the current example belongs to.
  GroupScope = Data.define(:group)
  class GroupScope
    def to_s
      description, location = group.metadata.values_at(:full_description, :location)
      "#{description.inspect} (#{location})"
    end

    def live? = RSpec.world.example_groups.include?(top_of(group)) || running?

    private

    def top_of(example_group) = example_group.parent_groups.last

    def running?
      example = RSpec.current_example or return false
      top_of(example.example_group).equal?(top_of(group))
    end
  end

  # One bench group's travelogs: its layer for each journey class, made over
  # the enclosing bench group's, which keeps a travelog visible in the group
  # that declares it and the groups nested in it; the trips it wrote; and the
  # whole-trip examples it has generated.
  class GroupTravelogs
    Travelogs = Journeys::Journey::TestBench::Travelogs
    Travelog = Journeys::Journey::TestBench::Travelog
    private_constant :Travelogs, :Travelog

    # `enclosing` is the enclosing bench group's `GroupTravelogs`, nil at the top.
    def initialize(group:, enclosing:)
      @group = group
      @enclosing = enclosing
      @layers = {}
      @trips = {}
      @generated = Set.new
    end

    # This group's layer for `journey_class`, made on first ask over the
    # enclosing group's layer, or over the class's own at the top.
    def layer(journey_class = described_class)
      @layers[journey_class] ||= enclosing_layer(journey_class).child(scope: GroupScope.new(group: @group))
    end

    # The layer `travelog name` declares on: this group's, or for `:default`,
    # the class's whole walk, the class's own. A `:default` from a group
    # nested in a bench group describing the same class is refused.
    def layer_declaring(name)
      return layer unless Travelog.default_name?(name)

      refuse_default_under_a_describer!
      Travelogs.for(described_class)
    end

    def record_trip(name, block) = @trips[name.to_sym] = block

    # The trip for the generated example of `name`: this group's, else the
    # nearest enclosing group's, stopping at a group that declares its own
    # `name`, since a trip written above it is for another travelog.
    def trip_for(name)
      key = name.to_sym
      return @trips[key] if @trips.key?(key)
      return if @layers[described_class]&.declared_here?(key)

      @enclosing&.trip_for(key)
    end

    # Records that this group has `name`'s generated example; true only the
    # first time, when the caller defines it.
    def claim_generated(name)
      key = name.to_sym
      return false if @generated.include?(key)

      @generated << key
      true
    end

    protected

    # The nearest of this group and the bench groups enclosing it that
    # describes `journey_class`, or nil.
    def group_describing(journey_class)
      return @group if @group.described_class == journey_class

      @enclosing&.group_describing(journey_class)
    end

    private

    def described_class = @group.described_class

    def enclosing_layer(journey_class)
      @enclosing ? @enclosing.layer(journey_class) : Travelogs.for(journey_class)
    end

    def refuse_default_under_a_describer!
      describer = @enclosing&.group_describing(described_class)
      return unless describer

      owner = Journeys::Journey.class_label(described_class)
      raise ArgumentError,
            "travelog :default is #{owner}'s own whole walk, the walk a bare retrace and every generated " \
            ":default example take, so only the first group describing #{owner} declares it, and " \
            "#{GroupScope.new(group: describer)} already describes #{owner}; name this group's story " \
            "(travelog :quiet_walk) and retrace(travelog: :quiet_walk)"
    end
  end
end
