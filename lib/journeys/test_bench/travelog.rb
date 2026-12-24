# frozen_string_literal: true

module Journeys
  module Journey
    class TestBench
      # A named story of one walk of a journey class: what the world answers,
      # where the walk goes, and the checkpoints it lays down.
      #
      # `at` is where the story starts. A bodied root has none. A branch names
      # its parent travelog in `from` and, in `at`, the stage of the class or
      # the checkpoint the parent lays down that it starts from. The snapshot
      # form, whose `body` is nil, starts from `snapshot` (a `Waypoint`) parked
      # at the stage `at` names. `ends_at` names the stage a bodied story
      # finishes at, nil when it runs to `:finished`.
      #
      # `from` is the parent's name as written; `parent` is the travelog it
      # resolved to where the branch was declared — nil for a root and for
      # `from: :default`, the class's own, which `Travelogs#lineage_of`
      # resolves when walked.
      Travelog = Data.define(:name, :journey_class, :from, :ends_at, :body, :snapshot, :at, :parent) do
        # Whether `name` names the travelog every journey class has.
        def self.default_name?(name) = name&.to_sym == Travelogs::DEFAULT_NAME

        def branches_from_default? = Travelog.default_name?(from)
      end

      # A journey class's travelogs, in layers. `Travelogs.for(klass)` is the
      # class's own layer, a `ClassLayer` kept for the life of the process, so
      # a story declared once at file-load time is visible to every scout
      # retracing it afterward. A `GroupLayer` made with `child` finds its own
      # declarations and every enclosing layer's; an enclosing layer never
      # finds a child's.
      #
      # Neither `Travelogs.for` nor `child` is thread-safe: layers are built
      # while spec files load, and parallel spec runs are separate processes.
      class Travelogs
        DEFAULT_NAME = :default

        # How a pure-Ruby caller labels a child layer: always live.
        GroupLabel = Data.define(:label)
        class GroupLabel
          def live? = true
          def to_s = label
        end

        # A bodied travelog's `from:`/`at:` pair: the travelog it branches
        # from, and the stage of the class or the checkpoint that travelog
        # lays down where it starts. The parent must already be declared, so
        # a chain of branches always ends at a root.
        class Branching
          def initialize(travelog:, from:, point:, layer:, class_label:)
            @travelog = travelog.inspect
            @from = from
            @point = point
            @layer = layer
            @class_label = class_label
            @parent = layer.find(from) if from && !Travelog.default_name?(from)
          end

          # The travelog `from` names, as the declaring layer sees it now: nil
          # for a root, and for the class's `:default`, which
          # `Travelogs#lineage_of` resolves when walked.
          attr_reader :parent

          # The reason this pair names no place to start, or nil when it does.
          def refusal
            return point_without_parent unless @from
            return undeclared_parent unless parent_declared?
            return parent_without_point unless @point
            return finished_point if @point == :finished

            parked_elsewhere
          end

          private

          def parent_declared? = @layer.declared?(@from)

          def parent_label = @from.inspect

          def point_without_parent
            return unless @point

            point = @point.inspect
            "travelog #{@travelog} names at: #{point} without from:. at: is where a branch starts " \
              "within the parent from: names (travelog #{@travelog}, from: :parent, at: #{point}); " \
              "a literal starting state takes snapshot: beside at: " \
              "(travelog #{@travelog}, at: #{point}, snapshot: { … })"
          end

          def undeclared_parent
            hiding = @layer.declared_out_of_sight(@from)
            hiding.empty? ? parent_declared_nowhere : parent_out_of_sight(hiding)
          end

          def parent_declared_nowhere
            parent = parent_label
            "travelog #{@travelog} branches from #{parent}, which is not declared for #{@class_label}; " \
              "declare #{parent} before it. from: names a travelog, not a checkpoint; to branch at a " \
              "checkpoint, name the travelog that lays it down, e.g. from: :the_parent, at: :its_checkpoint"
          end

          def parent_out_of_sight(hiding)
            parent = parent_label
            "travelog #{@travelog} branches from #{parent}, which is not visible from this group; " \
              "#{parent} is declared in #{hiding.join("; ")}. from: names a travelog of this group " \
              "or of a group it nests in: declare the branch inside that group, or #{parent} in a " \
              "group both share"
          end

          def parent_without_point
            parent = parent_label
            "travelog #{@travelog} branches from #{parent} without at:; name the stage of " \
              "#{@class_label} or the checkpoint #{parent} lays down where #{@travelog} starts"
          end

          def finished_point
            "travelog #{@travelog} branches from #{parent_label} at :finished; :finished is where " \
              "a scout ends, so branch at a stage or a checkpoint"
          end

          # A snapshot travelog runs no walk: it stands only at the stage it
          # parks on, so that is the one place a branch from it can start.
          def parked_elsewhere
            return unless @parent&.snapshot

            park = @parent.at
            return if park == @point

            parent = parent_label
            park_name = park.inspect
            "travelog #{@travelog} branches from #{parent} at #{@point.inspect}, but #{parent} is a " \
              "snapshot parked at #{park_name}; a branch from it can only start at #{park_name}"
          end
        end
        private_constant :Branching

        # The class's own layer: it owns `:default`, and keeps every layer
        # made beneath it, so a refusal can name the ones out of a layer's
        # sight.
        class ClassLayer < Travelogs
          def initialize(journey_class:)
            super
            @layers = []
          end

          def class_layer = self

          # Every layer sees the class's own, so nothing is out of its sight.
          def declared_out_of_sight(_name) = []

          def adopt(layer)
            @layers << layer
            layer
          end

          # The live labels of the layers declaring `name` that `seen_by`
          # does not see, in creation order.
          def hidden_from(name, seen_by:)
            @layers
              .select {|layer| layer.declared_here?(name) && !seen_by.sees?(layer) }
              .filter_map(&:visible_label)
          end

          # The implicit travelog every journey class has: provides nothing,
          # starts the subject `TestBench#retrace` was handed, traverses open
          # to the end. A file that declares its own `:default` replaces it,
          # simply by declaring it first.
          def default
            @travelogs[DEFAULT_NAME] ||= Travelog.new(
              name: DEFAULT_NAME, journey_class:, from: nil, ends_at: nil,
              body: ->(scout) { scout.traverse }, snapshot: nil, at: nil, parent: nil
            )
          end

          private

          def assert_declarable!(key)
            return unless declared_here?(key)

            class_label = Journey.class_label(journey_class)
            raise ArgumentError, "travelog #{key.inspect} is already declared for #{class_label}"
          end
        end

        # A layer beneath another, named by its `scope`, which answers `to_s`
        # (how a refusal names its group) and `live?` (whether a refusal may).
        class GroupLayer < Travelogs
          def initialize(journey_class:, parent:, scope:)
            super(journey_class:)
            @parent = parent
            @scope = scope
          end

          attr_reader :parent

          # How a refusal names this layer, or nil once its group is gone.
          def visible_label = (@scope.to_s if @scope.live?)

          def find(name) = super || @parent.find(name)

          def sees?(layer) = super || @parent.sees?(layer)

          def class_layer = @parent.class_layer

          # The live layers declaring `name` that this layer does not see.
          def declared_out_of_sight(name) = class_layer.hidden_from(name, seen_by: self)

          private

          def assert_declarable!(key)
            if Travelog.default_name?(key)
              class_label = Journey.class_label(journey_class)
              raise ArgumentError, "travelog :default belongs to #{class_label}'s own layer, not a group's"
            end
            return unless declared_here?(key)

            name = key.inspect
            raise ArgumentError,
                  "travelog #{name} is already declared in this group (#{@scope}); a nested or sibling " \
                  "group may declare its own #{name}, but one group declares a name once"
          end

          def require_default(name)
            hiding = declared_out_of_sight(name)
            if hiding.empty?
              super
            else
              raise ArgumentError,
                    "no travelog #{name.inspect} visible from #{@scope}; it is declared in " \
                    "#{hiding.join("; ")}. A travelog is visible in the group that declares it and the " \
                    "groups nested in it: move the example into that group, or declare the travelog in a " \
                    "group both share"
            end
          end
        end

        def self.for(journey_class) = ((@registry ||= {})[journey_class] ||= ClassLayer.new(journey_class:))

        def initialize(journey_class:)
          @journey_class = journey_class
          @travelogs = {}
        end

        def child(scope:)
          class_layer.adopt(GroupLayer.new(journey_class:, parent: self, scope:))
        end

        # Records the story; nothing in its body runs until a retrace walks it.
        # A `from:` parent is bound here, to the travelog this layer sees now.
        def declare(name, from: nil, at: nil, ends_at: nil, &body)
          key = name.to_sym
          branch_point = at&.to_sym
          assert_declarable!(key)
          unless body
            raise ArgumentError, "travelog #{key.inspect} has no body; add a do … end block, or give " \
                                 "snapshot: and at: for a literal starting state"
          end

          branching = Branching.new(travelog: key, from: from&.to_sym, point: branch_point, layer: self,
                                    class_label: Journey.class_label(journey_class))
          refusal = branching.refusal
          raise ArgumentError, refusal if refusal

          @travelogs[key] = Travelog.new(name: key, journey_class:, from: from&.to_sym,
                                         ends_at: ends_at&.to_sym, body:, snapshot: nil, at: branch_point,
                                         parent: branching.parent)
          key
        end

        # :reek:LongParameterList — one keyword per Waypoint channel a literal
        # starting state declares.
        # :reek:BooleanParameter — mirrors the Waypoint/Snapshot failed flag.
        def declare_snapshot(name, at:, members: {}, attributes: {}, error: nil, failed: false)
          key = name.to_sym
          assert_declarable!(key)
          # The same check `Waypoint#park` runs, moved earlier: the journey
          # class is already known here, so an unused snapshot travelog cannot
          # hide a typo'd member indefinitely.
          declared = journey_class.journey_snapshot_members.keys
          undeclared = members.keys.map(&:to_sym) - declared
          unless undeclared.empty?
            raise ArgumentError, "#{Journey.class_label(journey_class)} declares no snapshot member " \
                                 "#{undeclared.first.inspect}; it declares #{declared.inspect}"
          end

          waypoint = Waypoint.new(members:, attributes:, error:, failed:)
          @travelogs[key] = Travelog.new(name: key, journey_class:, from: nil, ends_at: nil,
                                         body: nil, snapshot: waypoint, at: at.to_sym, parent: nil)
          key
        end

        # The one lookup: this layer's declaration of `name`, or the nearest
        # enclosing layer's, or nil. Never vivifies the implicit `:default`.
        def find(name) = @travelogs[name.to_sym]

        # `:default` is always fetchable, declared or not — every journey
        # class has one — falling back to the class layer's auto-vivifying
        # `default`.
        def fetch(name) = find(name) || require_default(name)

        # The travelog and its ancestors, root first. Each branch's parent was
        # bound when it was declared, so the walk ends at a root; a branch
        # `from: :default` walks the class's `:default`.
        def lineage_of(travelog)
          parent = travelog.parent || (class_layer.default if travelog.branches_from_default?)
          parent ? [*lineage_of(parent), travelog] : [travelog]
        end

        # Same reasoning as `fetch`: `:default` is declared in the sense
        # every class has one, even before anything has vivified it.
        def declared?(name) = Travelog.default_name?(name) || !!find(name)

        # This layer's own declaration of `name`, ignoring enclosing layers.
        def declared_here?(name) = @travelogs.key?(name.to_sym)

        # Whether a declaration in `layer` is visible from here: it is this
        # layer or one enclosing it.
        def sees?(layer) = layer.equal?(self)

        # The class's own layer, which owns `:default`.
        def class_layer = raise(NotImplementedError, "#{self.class} answers its class layer")

        # The live labels of the layers declaring `name` that this layer does
        # not see.
        def declared_out_of_sight(_name)
          raise NotImplementedError, "#{self.class} answers what it cannot see"
        end

        private

        attr_reader :journey_class

        # Refuses `key` where this layer cannot declare it.
        def assert_declarable!(_key) = raise(NotImplementedError, "#{self.class} answers what it may declare")

        def require_default(name)
          return class_layer.default if Travelog.default_name?(name)

          raise ArgumentError, "no travelog #{name.inspect} for #{Journey.class_label(journey_class)}"
        end
      end
    end
  end
end
