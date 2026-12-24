# frozen_string_literal: true

require_relative "held/ratchet"
require_relative "implicit_world/telltale"
require_relative "implicit_world/settings"
require_relative "implicit_world/journey_classes"
require_relative "implicit_world/exempt_locations"
require_relative "implicit_world/hit"

module RuboCop
  module Cop
    module Journey
      # Reports a journey reading the world past its seams. A journey reads
      # the world only through its needs, its companions and its constructor
      # inputs (ADR-0005, ADR-0037), so that a spec can state every input and
      # a resumed run asks again for what it needs. A telltale is an
      # expression that reads the world directly: randomness, the clock, the
      # process environment, files, the network, globals reached past the
      # seams, and SQL `RANDOM()`. Each message names how to resolve its hit.
      #
      # A journey class is the nearest enclosing `class` or `module` whose
      # own body includes a journey module, or a class that inherits from a
      # journey superclass. The built-in journey modules are the framework's
      # own, `Journey` and `Journey::Durable`; an application adds the
      # modules its journeys include (here `Journeying` and
      # `ActiveModelJourney`) in `JourneyModules`, and its journey
      # superclasses in `JourneySuperclasses`. Both match on the constant's
      # last segment, so `Other::AccountPurge` matches `AccountPurge`; a grandchild
      # of a journey superclass does not, because a cop cannot follow a
      # hierarchy across files. A class merely containing a journey is not
      # one, while `Struct` and `Data` blocks inside a journey count as
      # journey code. Every method of a journey class is in scope. A clock
      # read through an injected receiver (`clock.now`, `@clock.current`) is
      # invisible to this cop. ADR-0040 asks that an instant the journey
      # decides be a named need, so a receiver that supplies one is for
      # review to catch.
      #
      # A row's own timestamps are Time telltales with a message of their
      # own. The built-in one is `.lodged_at`, the framework's lodging;
      # `RowStamps` adds an application's, here ActiveRecord's `.created_at`
      # and `.updated_at`, each written `.method`. They are receiver-blind, so
      # a collaborator's row read through a journey hits them as well; its
      # fix is then a need, or a hold in `Held` under Time.
      #
      # The built-in telltales are `Settings::DEFAULT_TELLTALES`, by
      # category. `Telltales` adds entries to a category, and nothing removes
      # a built-in one. An entry is written in one of these forms:
      #
      #   | Entry              | Matches                                     |
      #   |--------------------|---------------------------------------------|
      #   | `ENV`, `Net::HTTP` | the constant, alone or as a namespace       |
      #   | `Time.zone.now`    | the call on that constant and bare chain    |
      #   | `Podhost.*`   | any lower-case method called on it          |
      #   | `Fiber[]`          | the index method (`Fiber[]=` assigns)       |
      #   | `rand`             | the method called with no receiver          |
      #   | `.sample`          | the method called on any receiver           |
      #   | `.ago()`           | as above, only when given no arguments      |
      #   | `$stdin`           | the global variable                         |
      #   | two backticks      | a shell command in backticks or `%x`        |
      #   | `RANDOM` (Sql)     | `RANDOM()` inside any string part           |
      #
      # A SQL telltale counts once per string part: each line of a heredoc,
      # and each literal piece of an interpolated string.
      #
      # Five locations exempt some categories:
      #
      #   | Location                                | Exempt                     |
      #   |-----------------------------------------|----------------------------|
      #   | the body of a `need`/`need_fresh` block | Globals, Time, Randomness  |
      #   | the body of a companion's block         | every category except Time |
      #   | a clock a companion's block hands on    | Time                       |
      #   | `initialize`, defaults and body         | Globals                    |
      #   | a constant assigned at load             | Files                      |
      #
      # A need's default holds what non-journey code would write
      # (ADR-0040): `Time.current`, `Random.new_seed`. A companion's default
      # never reads the time to fix a value into its collaborator, but may
      # hand it a clock to call later: a lambda or proc literal (`-> {}`,
      # `lambda {}`, `proc {}`, `Proc.new {}`) given to a call directly as an
      # argument, or as a keyword argument's value. A literal called in place
      # (`.call`, `.()`, `.then`), or that is the companion's own value,
      # hands nothing over. Declared limits: a literal inside a braced hash
      # or any other container, and a lambda held in a local variable, are
      # not followed. A companion given `clock: Time` reads nothing.
      #
      # The arguments given to `need` or `companion` are not part of its
      # default. A constructor input is fixed at construction: a run resumed
      # through `find` asks its needs again but never re-runs its constructor
      # (ADR-0005). So a constructor default that reaches a global holds
      # whatever it held when the run began; prefer a need or companion
      # default.
      #
      # A draw is reported anywhere in a journey class except a need's or a
      # companion's default, and a `random:` argument does not excuse one. A
      # `companion(:rng) { Random.new }` declaration is itself quiet, since
      # its default is exempt.
      #
      # `Held` is a ratchet, per category and file: the exact number of hits
      # still allowed. It counts hits, not which hits, so trading one hit for
      # another in the same file and category stays silent. More hits than
      # held reports every hit with the counts; fewer reports the stale
      # allowance on the first line, naming the number to set. A held file
      # that is gone, or that `Include` and `Exclude` keep out, is never
      # investigated, so
      # spec/rubocop/cop/journey/implicit_world_held_allowances_spec.rb
      # checks those. A configuration the cop cannot read is reported once,
      # as an offense naming the entry to fix.
      #
      # @example
      #   # bad
      #   stage def pick = candidates.sample
      #
      #   # good
      #   stage def pick = @picked = picked_candidate
      #   need(:picked_candidate) { candidates.sample }
      #
      #   # bad
      #   stage def stamp = record.update!(stamped_at: Time.current)
      #
      #   # good
      #   stage def stamp = record.update!(stamped_at: time_stamped_at)
      #   need(:time_stamped_at, as: Time) { Time.current }
      #
      #   # good
      #   docket payload: -> { { stamped_at: time_stamped_at } }
      #   stage enact def stamp!(stamped_at:) = record.update!(stamped_at:)
      #   need(:time_stamped_at, as: Time) { Time.current }
      #
      #   # bad
      #   stage def pause = sleep(30)
      #
      #   # good
      #   stage def pause = wait for: 30
      #
      #   # good
      #   companion(:limiter) { RateLimiter.new(clock: -> { Time.current }) }
      #
      #   # bad
      #   stage def sweep = Podhost.note_repository.remove(*items)
      #
      #   # good
      #   need(:note_repository) { Podhost.note_repository }
      #   stage def sweep = note_repository.remove(*items)
      class ImplicitWorld < Base
        include Held::Ratchet

        # The configurations whose error has been reported, so a run reports
        # it once rather than in every file.
        REPORTED_CONFIG_ERRORS = ObjectSpace::WeakMap.new

        # An unreadable configuration leaves `@hits` unset, so the rest of
        # the file's investigation does nothing.
        def on_new_investigation
          @journey_classes = JourneyClasses.new(settings)
          @reported = {}.compare_by_identity
          @hits = []
        rescue Held::Unreadable => error
          report_config_error(error.message)
        end

        def record(node)
          return unless @hits

          hit = reported_hit(node) or return
          @hits << hit unless suppressed_by_outer_hit?(node)
        end
        alias on_send record
        alias on_csend record
        alias on_const record
        alias on_gvar record
        alias on_xstr record
        alias on_str record
        private :record

        def on_investigation_end
          return unless @hits

          report_held(@hits, settings.allowances)
        end

        private

        def settings = @settings ||= Settings.new(cop_config)

        def reported_hit(node)
          @reported.fetch(node) { @reported[node] = journey_hit(node) }
        end

        def journey_hit(node)
          owner = @journey_classes.journey_of(node) or return
          location = ExemptLocations.new(node, owner)
          telltale = settings.telltales.find {|candidate|
            candidate.match?(node) && !location.exempt?(candidate)
          }
          telltale && Hit.new(telltale:, node:)
        end

        def suppressed_by_outer_hit?(node)
          outer = node.parent
          outer&.call_type? && outer.receiver.equal?(node) &&
            (reported_hit(outer) || suppressed_by_outer_hit?(outer))
        end
      end
    end
  end
end
