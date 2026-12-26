# frozen_string_literal: true

require "rubocop"
require "rubocop/rspec/support"
require_relative "../../../../lib/rubocop/cop/journey/implicit_world"

RSpec.describe RuboCop::Cop::Journey::ImplicitWorld, :config do
  let(:ruby_version) { 3.3 }
  let(:held_path) { "app/models/podhost/held_run.rb" }
  let(:facade) { {"Telltales" => {"Globals" => ["Podhost.*"]}} }

  def message(category, telltale)
    case category
    when "Randomness"
      "Randomness: `#{telltale}` draws from the process's random source " \
      "inside a journey. Name the draw as a need asked by the stage " \
      "that uses it, with the plain call as its default: " \
      "`need(:picked_candidate) { candidates.sample }`."
    when "Time"
      "Time: `#{telltale}` reads the process clock inside a journey. Name " \
      "the instant as a need with `as: Time`, asked by the stage that " \
      "uses it (an enactment receives it through its `docket payload:`)."
    when "Environment"
      "Environment: `#{telltale}` reads the process environment inside a " \
      "journey. Read it from the application's configuration through a " \
      "companion, or take it as a constructor input the caller supplies."
    when "Files"
      "Files: `#{telltale}` touches the file system inside a journey. " \
      "Inject a companion that reads or writes it, and ask it inside a " \
      "named need."
    when "Network"
      "Network: `#{telltale}` reaches the network inside a journey. Inject " \
      "a companion that makes the request, and ask it inside a named need."
    when "Globals"
      "Globals: `#{telltale}` reaches a global past the journey's seams. " \
      "Reach it in a need or companion default, or else take it as a " \
      "constructor input."
    when "Sql"
      "Sql: `#{telltale}()` draws from the database's random source inside " \
      "a journey. Move the query into a companion, or order " \
      "deterministically."
    end
  end

  def wait_message(telltale)
    "Time: `#{telltale}` waits on the process clock inside a journey. " \
      "Wait with `wait for: seconds` instead."
  end

  def deadline_message(telltale)
    "Time: `#{telltale}` bounds a call by the process clock inside a " \
      "journey. Bound it with a deadline wake " \
      "(`wait on: … | Wake.at(deadline)`) or the companion's own timeout."
  end

  def row_stamp_message(telltale)
    "Time: `#{telltale}` reads a row's timestamp inside a journey. If this " \
      "is the run's own row, name the instant as a need whose default reads " \
      "it, asked by the stage that uses it."
  end

  def over(held, category, found)
    " #{held} #{category} held in this file, #{found} found."
  end

  def stale(held, category, found)
    "Held allows #{held} #{category} in this file, which now holds " \
      "#{found}; set it to #{found} under " \
      "`Journey/ImplicitWorld: Held: #{category}:` in .rubocop.yml."
  end

  def stale_none(held, category)
    "Held allows #{held} #{category} in this file, which now holds none; " \
      "delete its entry under " \
      "`Journey/ImplicitWorld: Held: #{category}:` in .rubocop.yml."
  end

  def held(counts) = {"Held" => counts}

  def expect_hit(category, label, hit, before: "", after: "",
                 text: message(category, label))
    expect_offense(<<~RUBY, before:, hit:, after:)
      class Run
        include Journey
        def x = %{before}%{hit}%{after}
                _{before}^{hit} #{text}
      end
    RUBY
  end

  def expect_quiet(expression)
    source = <<~RUBY
      class Run
        include Journey
        def x = #{expression}
      end
    RUBY
    expect_no_offenses(source)
  end

  describe "the Randomness category" do
    it("reports receiverless rand") { expect_hit("Randomness", "rand", "rand") }

    it "reports SecureRandom on the constant" do
      expect_hit("Randomness", "SecureRandom", "SecureRandom", after: ".uuid")
    end

    it "reports Random.new on the constant" do
      expect_hit("Randomness", "Random", "Random", after: ".new")
    end

    it "reports Random as the namespace of a longer constant" do
      expect_hit("Randomness", "Random", "Random", after: "::DEFAULT")
    end

    it "reports sample on any receiver, on the method name" do
      expect_hit("Randomness", ".sample", "sample",
                 before: "candidates.")
    end

    it "reports shuffle! on any receiver" do
      expect_hit("Randomness", ".shuffle!", "shuffle!",
                 before: "xs.")
    end

    it "reports sample through safe navigation" do
      expect_hit("Randomness", ".sample", "sample",
                 before: "ids&.")
    end

    it "reports rand called on Kernel" do
      expect_hit("Randomness", "Kernel.rand", "Kernel.rand", after: "(6)")
    end

    it "reports rand even when handed a random: keyword" do
      expect_hit("Randomness", "rand", "rand", after: "(random: generator)")
    end

    it "reports SecureRandom even when its call is handed a random: keyword" do
      expect_hit("Randomness", "SecureRandom", "SecureRandom",
                 after: ".hex(random: generator)")
    end

    it("accepts rand asked of a generator") { expect_quiet("generator.rand") }

    it "reports sample even when handed a generator as random:" do
      expect_hit("Randomness", ".sample", "sample",
                 before: "candidates.", after: "(random: generator)")
    end

    it "reports shuffle! even when handed a generator as random:" do
      expect_hit("Randomness", ".shuffle!", "shuffle!",
                 before: "xs.", after: "(random: r)")
    end

    it "reports a stage's draw handed a generator, and not the generator" do
      expect_offense(<<~RUBY)
        class Run
          include Journey
          companion(:generator) { Random.new }
          stage def pick = candidates.sample(random: generator)
                                      ^^^^^^ #{message('Randomness', '.sample')}
        end
      RUBY
    end

    it "tells a draw to become a need asked at: its stage" do
      offenses = inspect_source(<<~RUBY)
        class Run
          include Journey
          def x = candidates.sample
        end
      RUBY

      expect(offenses.map(&:message)).to contain_exactly(
        a_string_including("Name the draw as a need asked by the stage that uses it")
      )
    end

    it("accepts a receiverless sample") { expect_quiet("sample") }

    it "accepts a constant that only ends in Random" do
      expect_quiet("Podhost::Random.new")
    end
  end

  describe "the Time category" do
    it "reports Time.current" do
      expect_hit("Time", "Time.current", "Time.current")
    end

    it "reports Time.zone.now" do
      expect_hit("Time", "Time.zone.now", "Time.zone.now")
    end

    it "reports ago with no argument, on the method name" do
      expect_hit("Time", ".ago()", "ago", before: "2.days.")
    end

    it "reports a receiverless sleep as a wait" do
      expect_hit("Time", "sleep", "sleep", after: "(1)", text: wait_message("sleep"))
    end

    it("reports Date.today") { expect_hit("Time", "Date.today", "Date.today") }

    it "reports sleep called on Kernel as a wait" do
      expect_hit("Time", "Kernel.sleep", "Kernel.sleep",
                 after: "(1)", text: wait_message("Kernel.sleep"))
    end

    it "reports Timeout.timeout as a deadline" do
      expect_hit("Time", "Timeout.timeout", "Timeout.timeout",
                 after: "(5) { call }",
                 text: deadline_message("Timeout.timeout"))
    end

    it("reports Time.now") { expect_hit("Time", "Time.now", "Time.now") }

    it "reports the monotonic clock as a read, not a wait" do
      expect_hit("Time", "Process.clock_gettime", "Process.clock_gettime",
                 after: "(Process::CLOCK_MONOTONIC)")
    end

    it "reports the framework clock" do
      expect_hit("Time", "Journeys.clock", "Journeys.clock", after: ".call")
    end

    it("reports the framework's now") { expect_hit("Time", "Journeys.now", "Journeys.now") }

    it "leaves the framework's now in a need default to Journey/ConciergeInDefault" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          need(:at) { Journeys.now }
        end
      RUBY
    end

    it("accepts parsing in the zone") { expect_quiet("Time.zone.parse(x)") }

    it("accepts building a UTC time") { expect_quiet("Time.utc(2020)") }

    it "accepts a fixed local time in the zone" do
      expect_quiet("Time.zone.local(9999, 12, 31)")
    end

    it("accepts ago from a given instant") { expect_quiet("2.days.ago(now)") }

    it("accepts Time passed as a value") { expect_quiet("build(clock: Time)") }

    it("accepts an injected clock") { expect_quiet("@clock.current") }
  end

  describe "a row's own timestamps" do
    it "reports a stage reading its row's lodging" do
      expect_offense(<<~RUBY)
        class Run
          include Journey
          stage def s = journey_lodging.lodged_at
                                        ^^^^^^^^^ #{row_stamp_message(".lodged_at")}
        end
      RUBY
    end

    it "is clean for the same read in a need's default" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          need(:time_run_started, as: Time) { journey_lodging.lodged_at }
        end
      RUBY
    end

    it "reads a timestamp listed under Time, not RowStamps, as a plain clock read" do
      cop_config["Telltales"] = {"Time" => [".created_at"]}
      expect_hit("Time", ".created_at", "created_at", before: "record.")
    end

    it "is clean for the same read outside a journey" do
      expect_no_offenses(<<~RUBY)
        class Ledger
          def s = journey_lodging.lodged_at
        end
      RUBY
    end

    context "with ActiveRecord's stamps configured" do
      let(:cop_config) { {"RowStamps" => [".created_at", ".updated_at"]} }

      it "reports a row's creation as a row stamp" do
        expect_hit("Time", ".created_at", "created_at", before: "record.",
                                                        text: row_stamp_message(".created_at"))
      end

      it "reports a row's last write as a row stamp" do
        expect_hit("Time", ".updated_at", "updated_at", before: "record.",
                                                        text: row_stamp_message(".updated_at"))
      end
    end
  end

  # A wait is decided by the entry as written, so a configured call that
  # merely shares a waiting method's name reads the clock.
  describe "a configured telltale named like a wait" do
    let(:cop_config) do
      {"Telltales" => {"Time" => [".sleep", "Lock.timeout"]}}
    end

    it "reports a sleep sent to a receiver as a read" do
      expect_hit("Time", ".sleep", "sleep", before: "lock.", after: "(1)")
    end

    it "reports another constant's timeout as a read" do
      expect_hit("Time", "Lock.timeout", "Lock.timeout", after: "(5)")
    end
  end

  # A category with no message for a telltale's variant resolves it with its
  # plain one.
  context "with sleep listed under Randomness" do
    let(:cop_config) { {"Telltales" => {"Randomness" => ["sleep"]}} }

    it "reports it with the plain Randomness message" do
      expect_hit("Randomness", "sleep", "sleep", after: "(1)")
    end
  end

  describe "the Environment category" do
    it "reports an ENV read, on the constant" do
      expect_hit("Environment", "ENV", "ENV", after: '["X"]')
    end

    it "reports ENV.fetch" do
      expect_hit("Environment", "ENV", "ENV", after: '.fetch("X", "0")')
    end

    it("reports Rails.env") { expect_hit("Environment", "Rails.env", "Rails.env") }

    it "reports $stdin, on the global" do
      expect_hit("Environment", "$stdin", "$stdin", after: ".read")
    end

    it("reports a receiverless gets") { expect_hit("Environment", "gets", "gets") }

    it("accepts writing to $stdout") { expect_quiet("$stdout.puts") }

    it("accepts env asked of a collaborator") { expect_quiet("config.env") }
  end

  describe "the Files category" do
    it "reports File.read" do
      expect_hit("Files", "File.read", "File.read", after: "(path)")
    end

    it("reports backticks") { expect_hit("Files", "``", "`ls`") }

    it "reports a receiverless system" do
      expect_hit("Files", "system", "system", after: '("ls")')
    end

    it "reports Dir.glob" do
      expect_hit("Files", "Dir.glob", "Dir.glob", after: '("*.rb")')
    end

    it "reports IO.popen" do
      expect_hit("Files", "IO.popen", "IO.popen", after: '("ls")')
    end

    it "reports a Dir glob by index" do
      expect_hit("Files", "Dir[]", 'Dir["*.rb"]')
    end

    it("accepts joining paths") { expect_quiet("File.join(a, b)") }

    it("accepts expanding a path") { expect_quiet("File.expand_path(x)") }

    it("accepts system asked of a collaborator") { expect_quiet("shell.system") }
  end

  describe "the Network category" do
    it "reports Net::HTTP, on the constant" do
      expect_hit("Network", "Net::HTTP", "Net::HTTP", after: ".get(uri)")
    end

    it "reports URI.open" do
      expect_hit("Network", "URI.open", "URI.open", after: "(url)")
    end

    it("accepts building a GlobalID URI") { expect_quiet('URI::GID.build(app: "x")') }

    it("accepts parsing a URI") { expect_quiet("URI.parse(url)") }
  end

  describe "the Globals category" do
    it "reports Thread.current once, on the thread" do
      expect_hit("Globals", "Thread.current", "Thread.current", after: "[:x]")
    end

    it "reports a fiber-local read" do
      expect_hit("Globals", "Fiber[]", "Fiber[:x]")
    end

    it "reports a fiber-local write" do
      expect_offense(<<~RUBY)
        class Run
          include Journey
          def x
            Fiber[:x] = 1
            ^^^^^^^^^ #{message('Globals', 'Fiber[]=')}
          end
        end
      RUBY
    end

    it("accepts a constant in the facade's namespace") do
      expect_quiet("Podhost::Configuration")
    end

    it("accepts a pure framework function") { expect_quiet("Journeys.class_label(x)") }

    it "accepts a facade call when no list names the facade" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          stage def load = Podhost.note_repository
        end
      RUBY
    end

    context "with the facade added to Globals" do
      let(:cop_config) { facade }

      it "reports a facade call in a stage" do
        expect_offense(<<~RUBY)
          class Run
            include Journey
            stage def load = Podhost.note_repository
                             ^^^^^^^^^^^^^^^^^^^^^^^ #{message('Globals', 'Podhost.*')}
          end
        RUBY
      end

      it "accepts a capitalized conversion function on the facade" do
        expect_quiet("Podhost.TranscriptionFailure(error)")
      end
    end
  end

  describe "the Sql category" do
    it "reports RANDOM() in an order string" do
      expect_hit("Sql", "RANDOM", '"RANDOM()"', before: "order(", after: ")")
    end

    it "reports random ( ) in any case and spacing" do
      expect_hit("Sql", "RANDOM", '"random ( )"', before: "Arel.sql(", after: ")")
    end

    it "reports RANDOM() on its own line of a heredoc" do
      expect_offense(<<~RUBY)
        class Run
          include Journey
          def x = find_by_sql(<<~SQL)
            SELECT *
            ORDER BY RANDOM()
        ^^^^^^^^^^^^^^^^^^^^^ #{message('Sql', 'RANDOM')}
          SQL
        end
      RUBY
    end

    it "counts each literal piece of an interpolated string" do
      expect_offense(<<~'RUBY', sql: message("Sql", "RANDOM"))
        class Run
          include Journey
          def x = order("RANDOM(), #{column}, RANDOM()")
                         ^^^^^^^^^^ %{sql}
                                            ^^^^^^^^^^ %{sql}
        end
      RUBY
    end

    it("accepts the bare word random") { expect_quiet('where(kind: "random")') }

    it("accepts a longer function name") { expect_quiet('select("RANDOM_SEED()")') }
  end

  describe "the outermost hit" do
    let(:cop_config) { facade }

    def expect_stage_hit(category, label, hit, before: "", after: "",
                         text: message(category, label))
      expect_offense(<<~RUBY, before:, hit:, after:)
        class Run
          include Journey
          stage def s = %{before}%{hit}%{after}
                        _{before}^{hit} #{text}
        end
      RUBY
    end

    it "is the facade call, not the chain past it" do
      expect_stage_hit("Globals", "Podhost.*", "Podhost.transcriber_config",
                       after: ".evaluation.model")
    end

    it "is the thread, not the index into it" do
      expect_stage_hit("Globals", "Thread.current", "Thread.current", after: "[:x]")
    end

    it "is the constant, not the call on it" do
      expect_stage_hit("Randomness", "SecureRandom", "SecureRandom", after: ".uuid")
    end

    it "is the call on a matched receiver when both are listed" do
      expect_stage_hit("Randomness", ".shuffle", "shuffle",
                       before: "Random.new.")
    end

    it "is the outer sample handed random:, not the generator it is called on" do
      expect_stage_hit("Randomness", ".sample", "sample",
                       before: "Random.new(1).", after: "(random: r)")
    end

    it "is the outer sample handed random:, not the facade call it is called on" do
      expect_stage_hit("Randomness", ".sample", "sample",
                       before: "Podhost.x.", after: "(random: r)")
    end

    it "is the outer call across categories" do
      expect_stage_hit("Randomness", ".sample", "sample",
                       before: 'ENV.fetch("X").')
    end

    it "is clean for .sample in a need default" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          stage def s = need(:x) { Podhost.ids.sample }
        end
      RUBY
    end

    it "is nothing in a companion default" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          stage def s = companion(:c) { Podhost.c.shuffle }
        end
      RUBY
    end

    context "with an entry listed in two categories" do
      let(:cop_config) { {"Telltales" => {"Globals" => ["SecureRandom"]}} }

      it "goes to the first category that lists it" do
        expect_stage_hit("Randomness", "SecureRandom", "SecureRandom",
                         after: ".uuid")
      end
    end

    context "with a chain added to Environment" do
      let(:cop_config) do
        {"Telltales" => {"Environment" => ["Rails.application.config"]}}
      end

      it "is the longer listed call" do
        expect_stage_hit("Environment", "Rails.application.config",
                         "Rails.application.config")
      end
    end
  end

  # A clock or a sleeper asked through a companion is a receiver this cop
  # cannot see past. ADR-0040 asks that an instant the journey decides be a
  # named need, so a receiver that supplies one is for review to catch.
  describe "invisible to the cop by design" do
    let(:cop_config) { facade }

    it "is an instant asked of a companion" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          companion(:clock) { Time }
          need(:time_anonymized_at) { clock.now }
        end
      RUBY
    end

    it "is a sleep asked of a companion" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          companion(:sleeper) { Kernel }
          stage def pause = sleeper.sleep(seconds)
        end
      RUBY
    end
  end

  describe "following a message" do
    let(:cop_config) { facade }

    it "is clean for a draw named as a need asked at: its stage" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          stage def pick = @picked = picked_candidate
          need(:picked_candidate) { candidates.sample }
          need(:seeded_pick) { candidates.sample(random: r) }
        end
      RUBY
    end

    it "is clean for Time.current in a need default" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          need(:at) { Time.current }
        end
      RUBY
    end

    it "is clean for Time.current in a need def, which is the need's default" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          need def at! = Time.current
          need def pick!(candidates)
            candidates.sample
          end
        end
      RUBY
    end

    it "is clean for the environment read through a companion" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          companion(:settings) { ENV }
          need(:temperature) { settings.fetch("T") }
        end
      RUBY
    end

    it "is clean for a file read through a companion inside a need" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          companion(:schemas) { File }
          need(:schema) { schemas.read(path) }
        end
      RUBY
    end

    it "is clean for the facade reached in a need or companion default" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          need(:repo) { Podhost.repo }
          companion(:store) { Podhost.repo }
        end
      RUBY
    end

    it "is clean for a random order moved into a companion" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          companion(:picker) { Item.order("RANDOM()") }
        end
      RUBY
    end
  end

  describe "what counts as a journey class" do
    let(:time_now) { message("Time", "Time.now") }

    it "is not an includer of an unlisted module" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journeying
          def x = Time.now
        end
      RUBY
    end

    context "with Journeying listed" do
      let(:cop_config) { {"JourneyModules" => ["Journeying"]} }

      it "is an includer of a listed module" do
        expect_offense(<<~RUBY)
          class Run
            include Journeying
            def x = Time.now
                    ^^^^^^^^ #{time_now}
          end
        RUBY
      end

      it "is an includer of a listed module spelled with its namespace" do
        expect_offense(<<~RUBY)
          class Run
            include Journeys::Journeying
            def x = Time.now
                    ^^^^^^^^ #{time_now}
          end
        RUBY
      end
    end

    it "is an includer of Journey by default" do
      expect_offense(<<~RUBY)
        class Run
          include Journey
          def x = Time.now
                  ^^^^^^^^ #{time_now}
        end
      RUBY
    end

    it "is an includer of Journey spelled from the top level" do
      expect_offense(<<~RUBY)
        class Run
          include ::Journey
          def x = Time.now
                  ^^^^^^^^ #{time_now}
        end
      RUBY
    end

    it "is an includer of Journey among other modules" do
      expect_offense(<<~RUBY)
        class Run
          include Comparable, Journey
          def x = Time.now
                  ^^^^^^^^ #{time_now}
        end
      RUBY
    end

    it "is not an includer of a module nested in Journey" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journeys::ClassMethods
          def x = Time.now
        end
      RUBY
    end

    it "is not a class that includes no journey module" do
      expect_no_offenses(<<~RUBY)
        class Report
          def x = Time.now
        end
      RUBY
    end

    it "is not a class that only contains a journey" do
      expect_offense(<<~RUBY)
        class Adapter
          DEFAULT = ENV.fetch("X")

          class Completion
            include Journey
            def x = Time.now
                    ^^^^^^^^ #{time_now}
          end
        end
      RUBY
    end

    it "is not a plain class nested in a journey" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey

          class Snapshot
            def x = Time.now
          end
        end
      RUBY
    end

    it "takes in a Data block inside a journey" do
      expect_offense(<<~RUBY)
        class Run
          include Journey

          Point = Data.define(:a) do
            def x = Time.now
                    ^^^^^^^^ #{time_now}
          end
        end
      RUBY
    end

    it "is not a module that includes Journey inside an included block" do
      expect_no_offenses(<<~RUBY)
        module Mixin
          included do
            include Journey
          end

          def x = Time.now
        end
      RUBY
    end

    it "takes in singleton methods of a journey" do
      expect_offense(<<~RUBY)
        class Run
          include Journey

          class << self
            def build = Time.now
                        ^^^^^^^^ #{time_now}
          end

          def self.make = Time.now
                          ^^^^^^^^ #{time_now}
        end
      RUBY
    end

    it "is not a subclass of an unlisted superclass" do
      expect_no_offenses(<<~RUBY)
        class Purge < AccountPurge
          def x = Time.now
        end
      RUBY
    end

    context "with AccountPurge listed as a journey superclass" do
      let(:cop_config) { {"JourneySuperclasses" => ["AccountPurge"]} }

      it "is a subclass of it" do
        expect_offense(<<~RUBY)
          class Purge < AccountPurge
            def x = Time.now
                    ^^^^^^^^ #{time_now}
          end
        RUBY
      end

      it "is a subclass of it spelled with its namespace" do
        expect_offense(<<~RUBY)
          class Purge < Podhost::AccountPurge
            def x = Time.now
                    ^^^^^^^^ #{time_now}
          end
        RUBY
      end

      it "is not a grandchild of it" do
        expect_no_offenses(<<~RUBY)
          class HostPurge < Purge
            def x = Time.now
          end
        RUBY
      end
    end

    it "reports in a stage" do
      expect_offense(<<~RUBY)
        class Run
          include Journey
          stage def s = Time.now
                        ^^^^^^^^ #{time_now}
        end
      RUBY
    end

    it "reports in an enactment" do
      expect_offense(<<~RUBY)
        class Run
          include Journey
          enact def x! = Time.now
                         ^^^^^^^^ #{time_now}
        end
      RUBY
    end

    it "reports in a helper" do
      expect_offense(<<~RUBY)
        class Run
          include Journey
          def helper = Time.now
                       ^^^^^^^^ #{time_now}
        end
      RUBY
    end
  end

  describe "the exempt locations" do
    let(:cop_config) { facade }
    let(:facade_reached) { message("Globals", "Podhost.*") }

    it "exempt the facade in a need macro's default" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          need(:repo) { Podhost.repo }
        end
      RUBY
    end

    it "exempt the facade in an inline need's default, lambdas included" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey

          stage def s
            need(:x) { Podhost.foo }
            need(:y) { -> { Podhost.bar } }
          end
        end
      RUBY
    end

    it "exempt any category but Time in a companion default" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          companion(:repo) { Podhost.repo }
          companion(:e) { Random.new }
          companion(:s) { ENV }
          companion(:f) { File.read(p) }
        end
      RUBY
    end

    it "do not exempt Time in a companion default" do
      expect_offense(<<~RUBY)
        class Run
          include Journey
          companion(:clock) { Time.current }
                              ^^^^^^^^^^^^ #{message('Time', 'Time.current')}
        end
      RUBY
    end

    it "exempt the clock, sleeps and randomness in a need's default" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          need(:seed) { Random.new_seed }
          need(:paused) { sleep 1 }
          need(:ticks) { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
          need(:day) { Date.today }
        end
      RUBY
    end

    it "exempt the clock in a need_fresh default" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          stage def s = need_fresh(:time_checked) { Time.current }
        end
      RUBY
    end

    describe "a companion handing its collaborator a clock" do
      it "exempt the clock in a lambda handed as a keyword" do
        expect_no_offenses(<<~RUBY)
          class Run
            include Journey
            companion(:limiter) { RateLimiter.new(clock: -> { Time.current }) }
          end
        RUBY
      end

      it "exempt the clock in a lambda {} handed as an argument" do
        expect_no_offenses(<<~RUBY)
          class Run
            include Journey
            companion(:limiter) { RateLimiter.new(lambda { Time.current }) }
          end
        RUBY
      end

      it "exempt the clock in a proc {} handed as an argument" do
        expect_no_offenses(<<~RUBY)
          class Run
            include Journey
            companion(:limiter) { RateLimiter.new(proc { Time.current }) }
          end
        RUBY
      end

      it "exempt the clock in a Proc.new {} handed as an argument" do
        expect_no_offenses(<<~RUBY)
          class Run
            include Journey
            companion(:limiter) { RateLimiter.new(Proc.new { Time.current }) }
          end
        RUBY
      end

      it "exempt the clock in a numbered-parameter lambda" do
        expect_no_offenses(<<~RUBY)
          class Run
            include Journey
            companion(:limiter) { RateLimiter.new(clock: -> { Time.current + _1 }) }
          end
        RUBY
      end

      context "with Ruby 3.4's it parameter" do
        let(:ruby_version) { 3.4 }

        it "exempt the clock in an it-parameter lambda" do
          expect_no_offenses(<<~RUBY)
            class Run
              include Journey
              companion(:limiter) { RateLimiter.new(clock: -> { Time.current + it }) }
            end
          RUBY
        end
      end

      it "exempt the clock in a lambda handed in an options hash" do
        expect_no_offenses(<<~RUBY)
          class Run
            include Journey
            companion(:limiter) { RateLimiter.new(opts(clock: -> { Time.current })) }
          end
        RUBY
      end

      it "exempt nothing a bare Time already leaves clean" do
        expect_no_offenses(<<~RUBY)
          class Run
            include Journey
            companion(:limiter) { RateLimiter.new(clock: Time) }
          end
        RUBY
      end

      it "do not exempt a lambda called in place" do
        expect_offense(<<~RUBY)
          class Run
            include Journey
            companion(:a) { RateLimiter.new(at: -> { Time.current }.call) }
                                                     ^^^^^^^^^^^^ #{message('Time', 'Time.current')}
            companion(:b) { RateLimiter.new(at: -> { Time.current }.()) }
                                                     ^^^^^^^^^^^^ #{message('Time', 'Time.current')}
            companion(:c) { RateLimiter.new(at: -> { Time.current }.then { _1 }) }
                                                     ^^^^^^^^^^^^ #{message('Time', 'Time.current')}
          end
        RUBY
      end

      it "do not exempt a lambda that is the companion's own value" do
        expect_offense(<<~RUBY)
          class Run
            include Journey
            companion(:clock) { -> { Time.current } }
                                     ^^^^^^^^^^^^ #{message('Time', 'Time.current')}
          end
        RUBY
      end

      it "do not exempt an eager block" do
        expect_offense(<<~RUBY)
          class Run
            include Journey
            companion(:stamps) { Stamper.new(items.map { Time.current }) }
                                                         ^^^^^^^^^^^^ #{message('Time', 'Time.current')}
          end
        RUBY
      end

      it "do not exempt a time read to fix a cutoff" do
        expect_offense(<<~RUBY)
          class Run
            include Journey
            companion(:sweeper) { Sweeper.new(older_than: Time.current - 30.days) }
                                                          ^^^^^^^^^^^^ #{message('Time', 'Time.current')}
            companion(:pruner) { Sweeper.new(older_than: 30.days.ago) }
                                                                 ^^^ #{message('Time', '.ago()')}
          end
        RUBY
      end

      it "do not follow a literal inside a braced hash or another container" do
        expect_offense(<<~RUBY)
          class Run
            include Journey
            companion(:a) { RateLimiter.new({clock: -> { Time.current }}) }
                                                         ^^^^^^^^^^^^ #{message('Time', 'Time.current')}
            companion(:b) { RateLimiter.new([-> { Time.current }]) }
                                                  ^^^^^^^^^^^^ #{message('Time', 'Time.current')}
            companion(:c) { RateLimiter.new(opts: {clock: -> { Time.current }}) }
                                                               ^^^^^^^^^^^^ #{message('Time', 'Time.current')}
          end
        RUBY
      end

      it "do not count a literal outside the companion's own block" do
        expect_offense(<<~RUBY)
          class Run
            include Journey
            stage def s = run(-> { companion(:c) { Time.current } })
                                                   ^^^^^^^^^^^^ #{message('Time', 'Time.current')}
          end
        RUBY
      end

      it "do not exempt a lambda handed to a call in a stage body" do
        expect_offense(<<~RUBY)
          class Run
            include Journey
            stage def s = run(-> { Time.current })
                                   ^^^^^^^^^^^^ #{message('Time', 'Time.current')}
          end
        RUBY
      end
    end

    it "do not include a need sent to a receiver" do
      expect_offense(<<~RUBY)
        class Run
          include Journey
          other.need(:x) { Podhost.y }
                           ^^^^^^^^^ #{facade_reached}
        end
      RUBY
    end

    it "do not include a block given to a stage" do
      expect_offense(<<~RUBY)
        class Run
          include Journey
          stage(:x) { Podhost.y }
                      ^^^^^^^^^ #{facade_reached}
        end
      RUBY
    end

    it "exempt the facade in a constructor's defaults and body" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey

          def initialize(x: nil, repo: Podhost.repo)
            @repo = repo
            @x = x || Podhost.x
          end
        end
      RUBY
    end

    it "do not exempt the environment or the clock in a constructor" do
      expect_offense(<<~RUBY)
        class Run
          include Journey

          def initialize
            @t = ENV.fetch("T")
                 ^^^ #{message('Environment', 'ENV')}
            @at = Time.current
                  ^^^^^^^^^^^^ #{message('Time', 'Time.current')}
          end
        end
      RUBY
    end

    it "do not include a singleton method named initialize" do
      expect_offense(<<~RUBY)
        class Run
          include Journey
          def self.initialize = Podhost.x
                                ^^^^^^^^^ #{facade_reached}
        end
      RUBY
    end

    it "exempt a file read into a constant at load" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          SCHEMA = File.read(path)
        end
      RUBY
    end

    it "exempt only files in a constant at load" do
      expect_offense(<<~RUBY)
        class Run
          include Journey
          TEMP = ENV.fetch("T")
                 ^^^ #{message('Environment', 'ENV')}
        end
      RUBY
    end

    it "do not reach a file read inside a lambda held by a constant" do
      expect_offense(<<~RUBY)
        class Run
          include Journey
          LOADER = -> { File.read(path) }
                        ^^^^^^^^^ #{message('Files', 'File.read')}
        end
      RUBY
    end

    it "do not exempt the environment in a need's default" do
      expect_offense(<<~RUBY)
        class Run
          include Journey
          need(:temp) { ENV.fetch("T") }
                        ^^^ #{message('Environment', 'ENV')}
        end
      RUBY
    end

    it "do not include the arguments given to a need" do
      expect_offense(<<~RUBY)
        class Run
          include Journey
          need(:repo, Podhost.fallback) { 1 }
                      ^^^^^^^^^^^^^^^^ #{facade_reached}
        end
      RUBY
    end

    it "exempt the bodies of numbered-parameter blocks" do
      expect_no_offenses(<<~RUBY)
        class Run
          include Journey
          need(:repo) { Podhost.repo(_1) }
          companion(:generator) { Random.new(_1) }
        end
      RUBY
    end
  end

  describe "a journey shaped like the data purge" do
    let(:path) { "app/models/podhost/account_purge_like.rb" }
    let(:source) do
      <<~RUBY
        class AccountPurgeLike
          include Journey

          def initialize(show_filters: Podhost.show_filters_adapter,
                         preference_store: nil)
            @show_filters = show_filters
            @preference_store = preference_store || Podhost.y(id: 1)
          end

          stage def anonymize_records
            need(:anonymized_at) { Time.current }
          end

          stage def anonymize_usage
            need(:feature_usage_anonymized_at) { Time.current }
          end

          enact def delete_item_records!
            Podhost.note_repository(account_id:).remove_all
          end

          enact def anonymize_deduplication_runs!
            Podhost.reconciliation_store.anonymize(account_id:)
          end
        end
      RUBY
    end

    context "with nothing held" do
      let(:cop_config) { facade }

      it "reports the two facade reaches and not the clock in its need defaults" do
        expect_offense(<<~RUBY, path)
          class AccountPurgeLike
            include Journey

            def initialize(show_filters: Podhost.show_filters_adapter,
                           preference_store: nil)
              @show_filters = show_filters
              @preference_store = preference_store || Podhost.y(id: 1)
            end

            stage def anonymize_records
              need(:anonymized_at) { Time.current }
            end

            stage def anonymize_usage
              need(:feature_usage_anonymized_at) { Time.current }
            end

            enact def delete_item_records!
              Podhost.note_repository(account_id:).remove_all
              ^^^^^^^^^^^^^^^^^^^^^^^ #{message('Globals', 'Podhost.*')}
            end

            enact def anonymize_deduplication_runs!
              Podhost.reconciliation_store.anonymize(account_id:)
              ^^^^^^^^^^^^^^^^^^^^^^^^^^^^ #{message('Globals', 'Podhost.*')}
            end
          end
        RUBY
      end
    end

    context "with its hits held" do
      let(:cop_config) { facade.merge(held("Globals" => {path => 2})) }

      it("is silent") { expect_no_offenses(source, path) }
    end

    context "with its need defaults' clock reads still held" do
      let(:cop_config) do
        facade.merge(held("Time" => {path => 2}, "Globals" => {path => 2}))
      end

      it "reports the held Time count as stale" do
        expect_offense(<<~RUBY, path)
          class AccountPurgeLike
          ^^^^^^^^^^^^^^^^^^^^^^ #{stale_none(2, 'Time')}
          #{source.lines.drop(1).join.chomp}
        RUBY
      end
    end
  end

  describe "the Held ratchet" do
    let(:time_now) { message("Time", "Time.now") }

    context "with one Time hit held" do
      let(:cop_config) { held("Time" => {held_path => 1}) }

      it "is silent for exactly one hit" do
        expect_no_offenses(<<~RUBY, held_path)
          class Run
            include Journey
            def x = Time.now
          end
        RUBY
      end

      it "reports every hit, with the counts, when there are more" do
        expect_offense(<<~RUBY, held_path)
          class Run
            include Journey
            def a = Time.now
                    ^^^^^^^^ #{time_now}#{over(1, 'Time', 2)}
            def b = Time.now
                    ^^^^^^^^ #{time_now}#{over(1, 'Time', 2)}
          end
        RUBY
      end

      it "reports a stale allowance when the journey reads no world" do
        expect_offense(<<~RUBY, held_path)
          class Run
          ^^^^^^^^^ #{stale_none(1, 'Time')}
            include Journey
            def x = 1
          end
        RUBY
      end

      it "reports a stale allowance when no journey class remains" do
        expect_offense(<<~RUBY, held_path)
          class Report
          ^^^^^^^^^^^^ #{stale_none(1, 'Time')}
            def x = Time.now
          end
        RUBY
      end

      it "anchors a stale allowance on a magic comment line" do
        expect_offense(<<~RUBY, held_path)
          # frozen_string_literal: true
          ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ #{stale_none(1, 'Time')}

          class Report
          end
        RUBY
      end

      it "reports a stale allowance for an empty file, with no location" do
        offenses = inspect_source("", held_path)
        expect(offenses.map(&:message)).to eq([stale_none(1, "Time")])
        expect(offenses.first.location).to eq(RuboCop::Cop::Offense::NO_LOCATION)
      end

      it "does not lend the allowance to another file" do
        expect_offense(<<~RUBY, "app/models/podhost/other_run.rb")
          class Run
            include Journey
            def x = Time.now
                    ^^^^^^^^ #{time_now}
          end
        RUBY
      end
    end

    context "with two Time hits held" do
      let(:cop_config) { held("Time" => {held_path => 2}) }

      it "reports the stale allowance and silences the hit when there are fewer" do
        expect_offense(<<~RUBY, held_path)
          class Run
          ^^^^^^^^^ #{stale(2, 'Time', 1)}
            include Journey
            def x = Time.now
          end
        RUBY
      end
    end

    context "with a fake held" do
      let(:fake_path) { "lib/podhost/fakes/held_fake.rb" }
      let(:cop_config) { held("Time" => {fake_path => 1}) }

      it "is silent for exactly the held hits" do
        expect_no_offenses(<<~RUBY, fake_path)
          class FakeRun
            include Journey
            def x = Time.now
          end
        RUBY
      end

      it "reports every hit, with the counts, when there are more" do
        expect_offense(<<~RUBY, fake_path)
          class FakeRun
            include Journey
            def a = Time.now
                    ^^^^^^^^ #{time_now}#{over(1, 'Time', 2)}
            def b = Time.now
                    ^^^^^^^^ #{time_now}#{over(1, 'Time', 2)}
          end
        RUBY
      end
    end

    context "with Time held and a Globals hit besides" do
      let(:cop_config) { facade.merge(held("Time" => {held_path => 1})) }

      it "reports only the unheld category, without counts" do
        expect_offense(<<~RUBY, held_path)
          class Run
            include Journey
            def a = Time.now
            def b = Podhost.x
                    ^^^^^^^^^ #{message('Globals', 'Podhost.*')}
          end
        RUBY
      end
    end

    context "with one Globals hit held" do
      let(:cop_config) { facade.merge(held("Globals" => {held_path => 1})) }

      it "does not count an exempt hit" do
        expect_no_offenses(<<~RUBY, held_path)
          class Run
            include Journey
            need(:repo) { Podhost.repo }
            stage def s = Podhost.items
          end
        RUBY
      end
    end

    context "with two categories held and neither hit" do
      let(:cop_config) do
        held("Time" => {held_path => 1}, "Globals" => {held_path => 1})
      end

      it "reports every stale allowance in one offense on the first line" do
        expect_offense(<<~RUBY, held_path)
          class Run
          ^^^^^^^^^ #{stale_none(1, 'Time')} #{stale_none(1, 'Globals')}
            include Journey
          end
        RUBY
      end
    end
  end

  describe "a configuration error" do
    let(:cop_config) { {"Telltales" => {"Time" => ["Time..now"]}} }

    it "is reported as an offense naming the entry to fix" do
      offenses = inspect_source("x = 1\n", held_path)
      expect(offenses.map(&:message))
        .to eq(["cannot read telltale `Time..now` in Time."])
      expect(offenses.first.location).to eq(RuboCop::Cop::Offense::NO_LOCATION)
    end

    it "is reported once, leaving the files that follow silent" do
      inspect_source("x = 1\n", held_path)
      later = inspect_source(<<~RUBY, "app/models/podhost/later_run.rb")
        class Run
          include Journey
          def x = Time.now
        end
      RUBY
      expect(later).to be_empty
    end
  end
end
