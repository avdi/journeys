# frozen_string_literal: true

require "rubocop"
require "rubocop/rspec/support"
require_relative "../../../../lib/rubocop/cop/journey/enactment_action"

RSpec.describe RuboCop::Cop::Journey::EnactmentAction, :config do
  let(:ruby_version) { 3.4 }
  let(:held_path) { "app/models/podhost/held_run.rb" }

  def state_write(label)
    "StateWrites: an action wrote `#{label}`: a result the journey reads is " \
      "a need, or a transact if repeating the effect would be harmful."
  end

  def emit(label)
    "Emits: `#{label}` in an action. An emit about the result belongs in the " \
      "stage, which reads the result as a need or a transact; one about the " \
      "handover is a listener on `:effect_enacted`."
  end

  def loops(label)
    "Loops: `#{label}` loops in an action. A loop over effects lives in a " \
      "stage, which hands each item to a one-line enactment, or one call " \
      "hands the whole set over in one round trip."
  end

  def rescues
    "Rescues: `rescue` in an action. A failure raises out of the handover, " \
      "which then records nothing, for the stage to rescue or `fail_on` to " \
      "classify."
  end

  def run_ending(label)
    "RunEndings: `#{label}` in an action. Only a stage decides how the run ends."
  end

  def statements(limit = "1 statement")
    "Statements: an action is one handover, in at most #{limit}; this one " \
      "has more. A stage that does more is a `stage def` calling an `enact " \
      "def`, and argument shaping belongs in the docket's `payload:`."
  end

  def over(held, category, found)
    " #{held} #{category} held in this file, #{found} found."
  end

  def stale(held, category, found)
    "Held allows #{held} #{category} in this file, which now holds " \
      "#{found}; set it to #{found} under " \
      "`Journey/EnactmentAction: Held: #{category}:` in .rubocop.yml."
  end

  def stale_none(held, category)
    "Held allows #{held} #{category} in this file, which now holds none; " \
      "delete its entry under " \
      "`Journey/EnactmentAction: Held: #{category}:` in .rubocop.yml."
  end

  describe "the forms an action takes" do
    it "reads an enact def" do
      expect_offense(<<~RUBY)
        enact def x!
          @y = 1
          ^^ #{state_write('@y')}
        end
      RUBY
    end

    it "reads an endless enact def" do
      expect_offense(<<~RUBY)
        enact def x! = @y = 1
                       ^^ #{state_write('@y')}
      RUBY
    end

    it "reads a stage enact def" do
      expect_offense(<<~RUBY)
        stage enact def x!(item:) = emit("x", item:)
                                    ^^^^ #{emit('emit')}
      RUBY
    end

    it "reads a transact def, its options after the def" do
      expect_offense(<<~RUBY)
        transact def x!(a:) = (@y = a), as: Integer
                               ^^ #{state_write('@y')}
      RUBY
    end

    it "reads a block given to the enact declaration" do
      expect_offense(<<~RUBY)
        enact(:x) { @y = 1 }
                    ^^ #{state_write('@y')}
      RUBY
    end

    it "reads a block given to a transact declaration" do
      expect_offense(<<~RUBY)
        transact(:x, as: Integer) {|reference:| safe_emit("x", reference:) }
                                                ^^^^^^^^^ #{emit('safe_emit')}
      RUBY
    end

    it "reads the block a stage hands to an inline enact" do
      expect_offense(<<~RUBY)
        stage def go
          enact(:x, item) { items.each { store(_1) } }
                                  ^^^^ #{loops('each')}
        end
      RUBY
    end

    it "reads a numbered-parameter block" do
      expect_offense(<<~RUBY)
        enact(:x) { @y = _1 }
                    ^^ #{state_write('@y')}
      RUBY
    end

    it "reads an it block" do
      expect_offense(<<~RUBY)
        enact(:x) { @y = it }
                    ^^ #{state_write('@y')}
      RUBY
    end

    it "leaves a one-line handover alone, in every form" do
      expect_no_offenses(<<~RUBY)
        enact def a!(item:) = repository.store(item)
        stage enact def b!(account_id:) = filters.uninstall_all(account_id:)
        transact def c!(chunk:) = launcher.launch(chunk).id, as: Integer
        enact(:d) { preference_store.set(:x, nil) }
        enact def e!
          repository.remove_all
        end
      RUBY
    end

    it "leaves a stage, a need and a plain method alone" do
      expect_no_offenses(<<~RUBY)
        stage def go
          @items = need(:items) { repository.all.map(&:id) }
          @items.each { record(item: _1) }
          emit("go", count: @items.size)
        rescue StaleError
          fail!
        end
        need(:x) { rows.each { @seen << _1 } }
        def helper = @count += 1
      RUBY
    end

    it "leaves a bare enact, and an enact with a receiver, alone" do
      expect_no_offenses(<<~RUBY)
        enact :x, via: :y
        journey.enact(:x) { @y = 1 }
        other.enact def x! = @y = 1
      RUBY
    end

    it "leaves a method a body defines to that method" do
      expect_no_offenses(<<~RUBY)
        enact(:x) do
          Class.new { def y = @z = 1 }
        end
      RUBY
    end

    it "counts a hit inside an action nested in another once" do
      expect_offense(<<~RUBY)
        enact(:x) { enact(:y) { @z = 1 } }
                                ^^ #{state_write('@z')}
      RUBY
    end
  end

  describe "StateWrites" do
    {
      "@y ||= 1" => "@y",
      "@y += 1" => "@y",
      "@@y = 1" => "@@y",
      "@y[:k] ||= 1" => "@y[:k]",
      "self.count ||= 1" => "self.count",
      "self.count &&= 1" => "self.count"
    }.each do |source, label|
      it "reports `#{source}`" do
        expect_offense(<<~RUBY, source:, label:)
          enact def x! = %{source}
                         ^{label} #{state_write(label)}
        RUBY
      end
    end

    %w[<< push append prepend unshift concat insert merge!].each do |mutator|
      it "reports `#{mutator}` called on an ivar" do
        expect_offense(<<~RUBY, mutator:)
          enact def x! = @y.%{mutator}(1)
                         ^^ #{state_write('@y')}
        RUBY
      end
    end

    it "reports an ivar's element assigned" do
      expect_offense(<<~RUBY)
        enact def x! = @y[:k] = 1
                       ^^^^^^ #{state_write('@y[:k]')}
      RUBY
    end

    it "reports each target of a multiple assignment through an ivar or self" do
      expect_offense(<<~RUBY)
        enact def x! = (@y.a, self.b = 1, 2)
                        ^^^^ #{state_write('@y.a')}
                              ^^^^^^ #{state_write('self.b')}
      RUBY
    end

    it "reports an attribute assigned through an ivar" do
      expect_offense(<<~RUBY)
        enact def x! = @y.count = 1
                       ^^^^^^^^ #{state_write('@y.count')}
      RUBY
    end

    it "reports an ivar's element compounded" do
      expect_offense(<<~RUBY)
        enact def x! = @y[:k] += 1
                       ^^^^^^ #{state_write('@y[:k]')}
      RUBY
    end

    it "reports an assignment on self" do
      expect_offense(<<~RUBY)
        enact def x! = self.count = long_call(1, 2)
                       ^^^^^^^^^^ #{state_write('self.count')}
      RUBY
    end

    it "reports an element assigned on self" do
      expect_offense(<<~RUBY)
        enact def x! = self[:count] = 1
                       ^^^^^^^^^^^^ #{state_write('self[:count]')}
      RUBY
    end

    it "reports an attribute on self compounded" do
      expect_offense(<<~RUBY)
        enact def x! = self.count += 1
                       ^^^^^^^^^^ #{state_write('self.count')}
      RUBY
    end

    %w[update update! update_column update_columns increment! decrement!
       toggle! touch save save!].each do |write|
      it "reports `#{write}` on the run's own row" do
        expect_offense(<<~RUBY, write:)
          enact def x! = %{write}(:count)
                         ^{write} #{state_write(write)}
        RUBY
      end
    end

    it "reports a write to the run's own row through self" do
      expect_offense(<<~RUBY)
        enact def x! = self.update!(count: 1)
                            ^^^^^^^ #{state_write('update!')}
      RUBY
    end

    it "leaves reads, locals and other receivers alone" do
      expect_no_offenses(<<~RUBY)
        enact def a! = repository.store(@item)
        enact def b! = @items.each_slice(2)
        enact def c! = list << 1
        enact def d! = record.update!(count: 1)
        enact def e! = record.count += 1
        enact def f! = self.count
        enact def g!(item:) = @repository.store(item)
        enact def h!(item:) = @repository.delete(item)
        enact def i!(items:) = @repository.update(*items)
        enact def j! = @seen.clear
        enact def k!(key:) = @cache.delete(key)
      RUBY
    end
  end

  describe "Emits" do
    it "reports an emit through self" do
      expect_offense(<<~RUBY)
        enact def x! = self.emit("x")
                            ^^^^ #{emit('emit')}
      RUBY
    end

    it "leaves an emit through another receiver alone" do
      expect_no_offenses(<<~RUBY)
        enact def x! = telemetry.emit("x")
      RUBY
    end
  end

  describe "Loops" do
    %w[each each_with_index each_with_object each_slice each_cons each_key
       each_value each_pair map flat_map filter_map collect sum inject reduce
       select filter reject times upto downto step find_each find_in_batches
       in_batches].each do |iterator|
      it "reports a block given to `#{iterator}`" do
        expect_offense(<<~RUBY, iterator:)
          enact def x! = items.%{iterator} { store(_1) }
                               ^{iterator} #{loops(iterator)}
        RUBY
      end
    end

    it "reports `loop`" do
      expect_offense(<<~RUBY)
        enact def x! = loop { store(queue.pop) }
                       ^^^^ #{loops('loop')}
      RUBY
    end

    it "reports an iterator in argument position" do
      expect_offense(<<~RUBY)
        enact def x!(rows:) = report(rows.map { sweep(_1) })
                                          ^^^ #{loops('map')}
      RUBY
    end

    it "reports a loop over the action's own argument" do
      expect_offense(<<~RUBY)
        enact def x!(item:) = item.sources.each { cite(item, _1) }
                                           ^^^^ #{loops('each')}
      RUBY
    end

    {
      "while" => "while more? do store(queue.pop) end",
      "until" => "until done? do store(queue.pop) end",
      "for" => "for row in rows do store(row) end"
    }.each do |keyword, source|
      it "reports `#{keyword}`" do
        expect_offense(<<~RUBY, source:, keyword:)
          enact def x! = %{source}
                         ^{keyword} #{loops(keyword)}
        RUBY
      end
    end

    it "reports a loop that runs its body first" do
      expect_offense(<<~RUBY)
        enact(:x) do
          begin
            store(queue.pop)
          end while more?
              ^^^^^ #{loops('while')}
        end
      RUBY
    end

    it "reports a modifier while" do
      expect_offense(<<~RUBY)
        enact(:x) { store(queue.pop) while more? }
                                     ^^^^^ #{loops('while')}
      RUBY
    end

    it "leaves a method reference, a bare iterator and a non-iterator block alone" do
      expect_no_offenses(<<~RUBY)
        enact def a! = items.each(&:save!)
        enact def b! = repository.store(items.map)
        enact def c! = Record.transaction { Record.delete_all }
      RUBY
    end
  end

  describe "Rescues" do
    it "reports a rescue clause" do
      expect_offense(<<~RUBY)
        enact def x!
          store(item)
        rescue StaleError
        ^^^^^^ #{rescues}
          nil
        end
      RUBY
    end

    it "reports a rescue modifier" do
      expect_offense(<<~RUBY)
        enact def x! = (store(item) rescue nil)
                                    ^^^^^^ #{rescues}
      RUBY
    end

    it "reports each clause of a rescue inside a begin" do
      expect_offense(<<~RUBY)
        enact(:x) do
          begin
            store(item)
          rescue StaleError
          ^^^^^^ #{rescues}
            nil
          rescue FaultyError
          ^^^^^^ #{rescues}
            nil
          end
        end
      RUBY
    end
  end

  describe "RunEndings" do
    %w[fail! abandon!].each do |ending|
      it "reports `#{ending}` on the journey" do
        expect_offense(<<~RUBY, ending:)
          enact def x! = %{ending}(:stale)
                         ^{ending} #{run_ending(ending)}
        RUBY
      end
    end

    it "reports `fail!` through self" do
      expect_offense(<<~RUBY)
        enact def x! = self.fail!(:stale)
                            ^^^^^ #{run_ending('fail!')}
      RUBY
    end

    it "leaves another run's abandonment alone" do
      expect_no_offenses(<<~RUBY)
        enact def x!(run:) = run.abandon!(:purged)
      RUBY
    end
  end

  describe "Statements" do
    it "reports the second statement, once for three" do
      expect_offense(<<~RUBY)
        enact def x!
          a
          b
          ^ #{statements}
          c
        end
      RUBY
    end

    it "reports the second statement of a block" do
      expect_offense(<<~RUBY)
        enact(:x) do
          a
          b
          ^ #{statements}
        end
      RUBY
    end

    it "counts a local assignment as a statement" do
      expect_offense(<<~RUBY)
        enact def x!(eml:)
          attachments = [eml]
          delivery.deliver(attachments:)
          ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ #{statements}
        end
      RUBY
    end

    it "reads through a begin block" do
      expect_offense(<<~RUBY)
        enact def x!
          begin
            one
            two
            ^^^ #{statements}
          end
        end
      RUBY
    end

    it "reads through a rescue and an ensure" do
      expect_offense(<<~RUBY)
        enact def x!
          one
          two
          ^^^ #{statements}
        rescue StaleError
        ^^^^^^ #{rescues}
          nil
        ensure
          three
        end
      RUBY
    end

    it "reads through a begin block that holds a rescue" do
      expect_offense(<<~RUBY)
        enact(:x) do
          begin
            one
            two
            ^^^ #{statements}
          rescue StaleError
          ^^^^^^ #{rescues}
            nil
          end
        end
      RUBY
    end

    it "counts one statement wrapped in begin, rescue or ensure as one" do
      expect_no_offenses(<<~RUBY)
        enact def a!
          begin
            one
          end
        end
        enact def b!
          one
        ensure
          two
        end
      RUBY
    end

    it "counts statements nested in one if or transaction as one" do
      expect_no_offenses(<<~RUBY)
        enact def b! = (ready? ? one : two)
        enact def c!
          Record.transaction do
            one
            two
          end
        end
      RUBY
    end

    it "leaves an empty action alone" do
      expect_no_offenses(<<~RUBY)
        enact def x!; end
        enact(:y) {}
      RUBY
    end

    context "with MaxStatements: 2" do
      let(:cop_config) { {"MaxStatements" => 2} }

      it "allows two and reports the third" do
        expect_offense(<<~RUBY)
          enact def x!
            a
            b
            c
            ^ #{statements('2 statements')}
          end
        RUBY
      end
    end
  end

  it "leaves what its limits name unread" do
    expect_no_offenses(<<~RUBY)
      enact def a! = fail_stepped_after_purge(:x)
      enact def b! = telemetry.emit("x")
      enact def c! = logger.info("x")
      enact def d! = raise(StaleError)
      enact def e! = instance_variable_set(:@y, 1)
      enact def f! = items.each(&:save!)
    RUBY
  end

  it "reports one action in each category it breaks" do
    expect_offense(<<~RUBY)
      enact def x!
        @y = items.map { store(_1) }
        ^^ #{state_write('@y')}
                   ^^^ #{loops('map')}
        emit("x")
        ^^^^^^^^^ #{statements}
        ^^^^ #{emit('emit')}
      end
    RUBY
  end

  describe "the Held ratchet" do
    context "with one StateWrites hit held" do
      let(:cop_config) { {"Held" => {"StateWrites" => {held_path => 1}}} }

      it "is silent for exactly one hit" do
        expect_no_offenses(<<~RUBY, held_path)
          enact def x! = @y = 1
        RUBY
      end

      it "reports every hit, with the counts, when there are more" do
        expect_offense(<<~RUBY, held_path)
          enact def a! = @y = 1
                         ^^ #{state_write('@y')}#{over(1, 'StateWrites', 2)}
          enact def b! = @z = 1
                         ^^ #{state_write('@z')}#{over(1, 'StateWrites', 2)}
        RUBY
      end

      it "reports a stale allowance when the file holds none" do
        expect_offense(<<~RUBY, held_path)
          enact def x! = store(item)
          ^^^^^^^^^^^^^^^^^^^^^^^^^^ #{stale_none(1, 'StateWrites')}
        RUBY
      end

      it "reports a stale allowance for an empty file, with no location" do
        offenses = inspect_source("", held_path)
        expect(offenses.map(&:message)).to eq([stale_none(1, "StateWrites")])
        expect(offenses.first.location).to eq(RuboCop::Cop::Offense::NO_LOCATION)
      end

      it "counts a hit inside an action nested in another once" do
        expect_no_offenses(<<~RUBY, held_path)
          enact(:x) { enact(:y) { @z = 1 } }
        RUBY
      end

      it "does not lend the allowance to another file" do
        expect_offense(<<~RUBY, "app/models/podhost/other_run.rb")
          enact def x! = @y = 1
                         ^^ #{state_write('@y')}
        RUBY
      end

      it "does not lend the allowance to another category" do
        expect_offense(<<~RUBY, held_path)
          enact def a! = @y = 1
          enact def b! = emit("x")
                         ^^^^ #{emit('emit')}
        RUBY
      end
    end

    context "with two hits held in each of two categories" do
      let(:cop_config) do
        {"Held" => {"Loops" => {held_path => 2}, "Statements" => {held_path => 2}}}
      end

      it "reports each stale allowance on the first line" do
        expect_offense(<<~RUBY, held_path)
          enact def x! = items.each { store(_1) }
          ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ #{stale(2, 'Loops', 1)} #{stale_none(2, 'Statements')}
        RUBY
      end
    end
  end

  describe "a configuration error" do
    {
      {"MaxStatements" => 0} => "MaxStatements must be a positive integer.",
      {"MaxStatements" => "1"} => "MaxStatements must be a positive integer.",
      {"Held" => {"Loop" => {"a.rb" => 1}}} => "unknown category `Loop` in Held.",
      {"Held" => {"Loops" => {"a.rb" => 0}}} => "Held Loops count for a.rb must be a positive integer."
    }.each do |bad_config, message|
      context "with #{bad_config}" do
        let(:cop_config) { bad_config }

        it "is reported once, naming the entry to fix" do
          offenses = inspect_source("enact def x! = @y = 1\n", held_path)
          later = inspect_source("enact def x! = @y = 1\n", "app/models/podhost/later_run.rb")
          expect(offenses.map(&:message)).to eq([message])
          expect(later).to be_empty
        end
      end
    end
  end
end
