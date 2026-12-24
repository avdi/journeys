# frozen_string_literal: true

require "rubocop"
require "rubocop/rspec/support"
require_relative "../../../../lib/rubocop/cop/journey/undeclared_world_read"

RSpec.describe RuboCop::Cop::Journey::UndeclaredWorldRead, :config do
  let(:ruby_version) { 3.3 }
  let(:held_path) { "app/models/podhost/held_run.rb" }

  def companion_message(read)
    "Companions: `#{read}` reads the world through a companion from a plain method body. A " \
      "companion is a collaborator, not a free pass to read the world: make the read a `need` " \
      "asked by the stage that uses it, or hand the result straight to an `enact` or `excurse`."
  end

  def record_message(read)
    "Records: `#{read}` reads rows from a plain method body. Make the read a `need` asked by " \
      "the stage that uses it, answered by a companion, or hand the result straight to an `enact` " \
      "or `excurse`."
  end

  def journey(body) = "class Run\n  include Journey\n#{body.gsub(/^/, "  ")}end\n"

  def expect_quiet(body) = expect_no_offenses(journey(body))

  # Annotates the first line holding each read with carets under it, and the
  # message of its kind.
  def expect_reads(body, *flat_reads, path: nil, suffix: "")
    reads = flat_reads.each_slice(2).to_a
    lines = body.lines(chomp: true).flat_map {|line|
      found = reads.find {|(_kind, text)| line.include?(text) }
      found ? [line, caret_line(line, *found, suffix)] : [line]
    }
    source = journey(lines.join("\n") + "\n")
    path ? expect_offense(source, path) : expect_offense(source)
  end

  def caret_line(line, kind, text, suffix)
    message = kind == :companion ? companion_message(text) : record_message(text)
    "#{" " * line.index(text)}#{"^" * text.length} #{message}#{suffix}"
  end

  describe "a read on a companion" do
    it "reports a read verb on a name ending _repository" do
      expect_reads(<<~RUBY, :companion, "note_repository.find")
        def x = note_repository.find(1)
      RUBY
    end

    it "reports a read verb on each collaborator suffix" do
      %w[_store _adapter _policy].each do |suffix|
        read = "thing#{suffix}.where"
        expect_reads("def x = #{read}(a: 1)", :companion, read)
      end
    end

    it "reports a repository's own query verb" do
      expect_reads(<<~RUBY, :companion, "note_repository.including_drafts")
        def x = note_repository.including_drafts.select(&:draft?)
      RUBY
    end

    it "reports a read on a companion declared in the class, whatever it is named" do
      expect_reads(<<~RUBY, :companion, "ledger.count")
        companion(:ledger) { Ledger.new }
        def x = ledger.count
      RUBY
    end

    it "reports a read on a maker's product" do
      expect_reads(<<~RUBY, :companion, "note_repository_maker.call(account_id:).pertinent_until_before")
        def x = note_repository_maker.call(account_id:).pertinent_until_before(cutoff)
      RUBY
    end

    it "reports a read through safe navigation" do
      expect_reads(<<~RUBY, :companion, "note_repository&.find")
        def x = note_repository&.find(1)
      RUBY
    end

    it "reports the read, not what is chained on its result" do
      expect_reads(<<~RUBY, :companion, "note_repository.find")
        def x = note_repository.find(1).first
      RUBY
    end

    it "reads a configured verb" do
      source = journey("def x = note_repository.expiring\n")
      expect_no_offenses(source)
    end

    context "with the verb configured" do
      let(:cop_config) { {"ReadVerbs" => ["expiring"]} }

      it "reports it" do
        expect_reads(<<~RUBY, :companion, "note_repository.expiring")
          def x = note_repository.expiring
        RUBY
      end
    end

    it "leaves a write verb alone" do
      expect_quiet("def x = note_repository.remove(item)\n")
    end

    it "leaves a read on a name that is no collaborator alone" do
      expect_quiet("def x = candidates.find(1)\n")
    end

    it "leaves a read on a local variable or an instance variable alone" do
      expect_quiet("def x\n  rows = []\n  rows.first + @rows.last\nend\n")
    end

    it "leaves a read on a call with arguments alone" do
      expect_quiet("def x = note_repository(user).find(1)\n")
    end

    it "leaves a read on a receiver that is a row the journey holds alone" do
      expect_quiet("def x = @row.items.where(a: 1)\n")
    end
  end

  describe "a read on a record" do
    it "reports a relation read on a constant" do
      expect_reads(<<~RUBY, :record, "NoteSweepVisit.where(account_id: ids).pluck")
        def x = NoteSweepVisit.where(account_id: ids).pluck(:swept_at)
      RUBY
    end

    it "reports a read verb on the bare constant" do
      expect_reads(<<~RUBY, :record, "Visit.find_by")
        def x = Visit.find_by(id: 1)
      RUBY
    end

    it "reports a read on a namespaced constant" do
      expect_reads(<<~RUBY, :record, "EpisodeImport::Record.exists?")
        def x = EpisodeImport::Record.exists?(id: 1)
      RUBY
    end

    it "reports a read in a class method of the journey" do
      expect_reads(<<~RUBY, :record, "Visit.maximum")
        def self.recency = Visit.maximum(:created_at)
      RUBY
    end

    it "reports a read narrowed by a relation builder" do
      expect_reads(<<~RUBY, :record, "Visit.joins(:run).order(:id).last")
        def x = Visit.joins(:run).order(:id).last
      RUBY
    end

    it "leaves an in-memory constant alone" do
      expect_quiet("def x = [Array.new(2).first, Struct.new(:a).first, Set.new.to_a]\n")
    end

    it "leaves a constant written in capitals alone" do
      expect_quiet("def x = STAGES.first + ItemStatuses::ALL.count\n")
    end

    it "leaves the journey's own row class alone" do
      expect_quiet("def x = Record.exists?(id:)\n")
    end

    it "leaves a read on a relation not rooted in a constant alone" do
      expect_quiet("def x = rows.where(a: 1).first\n")
    end

    it "leaves a constructor alone" do
      expect_quiet("def x = Visit.new(a: 1)\n")
    end

    context "with a constant configured as no record" do
      let(:cop_config) { {"NotRecords" => ["Catalog"]} }

      it "leaves it alone" do
        expect_quiet("def x = Catalog.find(1)\n")
      end
    end
  end

  describe "where a read is exempt" do
    it "is not read in a need's block" do
      expect_quiet("need(:rows) { note_repository.find(1) }\ndef x = rows\n")
      expect_quiet("def x = need(:rows) { note_repository.find(1) }\n")
    end

    it "is not read in a need def, which is the need's default" do
      expect_quiet("need def rows! = note_repository.find(1)\n")
      expect_quiet("need def rows!(id)\n  note_repository.find(id)\nend\n")
    end

    it "is still read in a def beside a need def" do
      expect_reads(<<~RUBY, :companion, "note_repository.find")
        need def rows! = 1
        def x = note_repository.find(1)
      RUBY
    end

    it "is not read in a need_fresh block" do
      expect_quiet("def x = need_fresh(:rows) { Visit.where(a: 1).to_a }\n")
    end

    it "is not read in a companion's block" do
      expect_quiet("def x = companion(:visits) { Visit.where(a: 1).first }\n")
    end

    it "is not read in an enact def" do
      expect_quiet("enact def remove!(ids:) = note_repository.find(*ids)\n")
    end

    it "is not read in a staged transact def" do
      expect_quiet("stage transact def confirm!(ids:)\n  note_repository.find(*ids)\nend\n")
    end

    it "is not read in an enact block" do
      expect_quiet("def x = enact(:remove) { note_repository.find(1) }\n")
    end

    it "is not read in an excurse block" do
      expect_quiet("def x = excurse(Child) { Visit.where(a: 1).first }\n")
    end

    it "is not read when handed straight to an enact" do
      expect_quiet("def x = enact(:remove, note_repository.find(1))\n")
    end

    it "is not read when handed straight to an excurse as a keyword" do
      expect_quiet("def x = excurse(Child, items: note_repository.find(*ids), account_id:)\n")
    end

    it "is not read when a chain it starts is handed straight" do
      expect_quiet("def x = excurse(Child, items: note_repository.find(*ids).select(&:draft?))\n")
    end

    it "is not read when handed straight to an enactment the class declares" do
      expect_quiet("enact def remove!(items:) = nil\ndef x = remove!(items: note_repository.find(1))\n")
    end

    it "is read when handed to a method the class does not declare as an action" do
      expect_reads(<<~RUBY, :companion, "note_repository.find")
        def x = remove!(items: note_repository.find(1))
      RUBY
    end

    it "is read when held in a local variable before it is handed over" do
      expect_reads(<<~RUBY, :companion, "note_repository.find")
        def x
          items = note_repository.find(1)
          enact(:remove, items)
        end
      RUBY
    end

    it "is read in every clause of a stage" do
      expect_reads(<<~RUBY, :record, "Visit.count", :record, "Visit.first")
        stage def x
          Visit.count
        rescue StandardError
          Visit.first
        end
      RUBY
    end

    it "is not read outside a method" do
      expect_quiet("ROWS = Visit.where(a: 1).to_a\nbefore_stage { note_repository.find(1) }\n")
    end
  end

  describe "what counts as a journey class" do
    it "is not read outside a journey" do
      expect_no_offenses("class Plain\n  def x = note_repository.find(1)\nend\n")
    end

    it "is read in a journey nested in a class" do
      expect_offense(<<~RUBY)
        class Outer
          class Inner
            include Journey
            def x = note_repository.find(1)
                    ^^^^^^^^^^^^^^^^^^^^ #{companion_message("note_repository.find")}
          end
        end
      RUBY
    end

    it "is not read in a class that merely contains a journey" do
      expect_no_offenses(<<~RUBY)
        class Outer
          class Inner
            include Journey
          end
          def x = note_repository.find(1)
        end
      RUBY
    end
  end

  describe "Held" do
    let(:cop_config) do
      {"Held" => {"Companions" => {held_path => 1}, "Records" => {held_path => 1}}}
    end

    def over(held, category, found) = " #{held} #{category} held in this file, #{found} found."

    it "allows the held count and no more" do
      expect_no_offenses(journey("def x = note_repository.find(1)\ndef y = Visit.first\n"), held_path)
    end

    it "reports every hit of a category once it exceeds its allowance" do
      expect_reads("def x = note_repository.find(1)\ndef y = note_repository.find(2)\ndef z = Visit.first",
                   :companion, "note_repository.find", path: held_path, suffix: over(1, "Companions", 2))
    end

    it "reports a stale allowance on the first line, naming the number to set" do
      expect_offense(<<~RUBY, held_path)
        class Run
        ^^^^^^^^^ Held allows 1 Companions in this file, which now holds none; delete its entry under `Journey/UndeclaredWorldRead: Held: Companions:` in .rubocop.yml.
          include Journey
          def y = Visit.first
        end
      RUBY
    end

    it "holds nothing for a file with no entry" do
      expect_reads("def x = note_repository.find(1)", :companion, "note_repository.find",
                   path: "app/models/podhost/other.rb")
    end
  end

  describe "configuration" do
    context "with an unreadable verb" do
      let(:cop_config) { {"ReadVerbs" => ["Not A Verb"]} }

      it "reports it once as an offense naming the entry" do
        messages = inspect_source("x = 1\n").map(&:message)
        expect(messages).to eq(["`Not A Verb` in ReadVerbs is not a method name."])
      end
    end

    context "with an unknown Held category" do
      let(:cop_config) { {"Held" => {"Files" => {held_path => 1}}} }

      it "reports it" do
        expect(inspect_source("x = 1\n").map(&:message)).to eq(["unknown category `Files` in Held."])
      end
    end
  end

  describe "the journey modules of Journey/ImplicitWorld" do
    let(:other_cops) { {"Journey/ImplicitWorld" => {"JourneyModules" => ["Journeying"]}} }

    it "decides a journey class" do
      expect_offense(<<~RUBY)
        class Run
          include Journeying
          def x = note_repository.find(1)
                  ^^^^^^^^^^^^^^^^^^^^ #{companion_message("note_repository.find")}
        end
      RUBY
    end
  end
end
