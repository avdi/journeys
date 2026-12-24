# frozen_string_literal: true

require "spec_helper"

RSpec.describe Journeys::Journey::TerminalErrors do
  subject(:terminal_errors) { described_class.new }

  let(:broad)   { Class.new(StandardError) }
  let(:narrow)  { Class.new(broad) }
  let(:sibling) { Class.new(broad) }

  describe "a Module or Class matcher that an earlier declaration already covers" do
    before { terminal_errors.add(broad, reason: :first) }

    it "is refused under a different reason, where it could never be reached" do
      expect { terminal_errors.add(narrow, reason: :second) }
        .to raise_error(ArgumentError, include("through #{broad.inspect}, which covers it"))
    end

    it "is refused when the covering matcher is a Module the error includes" do
      shared = Module.new
      terminal_errors.add(shared, reason: :shared)
      implementer = Class.new(StandardError) { include shared }

      expect { terminal_errors.add(implementer, reason: :other) }
        .to raise_error(ArgumentError, /already declared terminal as :shared/)
    end

    it "is refused when the covering declaration is not the first one" do
      declarations = described_class.new
      declarations.add(Class.new(StandardError), reason: :unrelated)
      declarations.add(broad, reason: :first)

      expect { declarations.add(narrow, reason: :second) }
        .to raise_error(ArgumentError, /already declared terminal as :first/)
    end

    it "is accepted under the same reason" do
      expect { terminal_errors.add(narrow, reason: :first) }.not_to raise_error
      expect(terminal_errors.reason_for(narrow.new)).to eq(:first)
    end

    it "leaves the refused matcher undeclared" do
      suppress(ArgumentError) { terminal_errors.add(narrow, reason: :second) }

      expect(terminal_errors.to_a).to eq([broad])
    end
  end

  describe "a broader matcher declared after a narrower one" do
    before { terminal_errors.add(narrow, reason: :narrow) }

    it "is accepted under a different reason, and the narrower wins for its own errors" do
      terminal_errors.add(broad, reason: :broad)

      expect(terminal_errors.reason_for(narrow.new)).to eq(:narrow)
      expect(terminal_errors.reason_for(sibling.new)).to eq(:broad)
    end
  end

  describe "a matcher beside a sibling under a different reason" do
    it "is accepted, since neither covers the other" do
      terminal_errors.add(narrow, reason: :narrow)

      expect { terminal_errors.add(sibling, reason: :sibling) }.not_to raise_error
    end
  end

  describe "a matcher that is not a Module" do
    it "is accepted after a covering Module under a different reason" do
      terminal_errors.add(broad, reason: :first)

      expect { terminal_errors.add(->(error) { error.message == "x" }, reason: :second) }
        .not_to raise_error
    end

    it "does not shadow a later Module under a different reason" do
      terminal_errors.add(->(_error) { false }, reason: :first)

      expect { terminal_errors.add(narrow, reason: :second) }.not_to raise_error
    end

    it "keeps two unrelated Class matchers, each under its own reason" do
      terminal_errors.add(broad, reason: :first)
      terminal_errors.add(Class.new(StandardError), reason: :second)

      expect(terminal_errors.reasons).to eq(%i[first second])
    end
  end

  describe "a Module whose own === decides what it matches" do
    let(:tagged) do
      Module.new { def self.===(error) = error.is_a?(self) && error.message != "skip" }
    end

    it "does not refuse an implementer under another reason" do
      terminal_errors.add(tagged, reason: :first)
      narrowing = tagged
      implementer = Class.new(StandardError) { include narrowing }

      expect { terminal_errors.add(implementer, reason: :second) }.not_to raise_error
    end

    it "does not refuse a later Class whose own === reaches beyond its subclasses" do
      terminal_errors.add(broad, reason: :first)
      wide = Class.new(broad) { def self.===(error) = error.is_a?(ArgumentError) }

      expect { terminal_errors.add(wide, reason: :second) }.not_to raise_error
    end
  end

  describe "an identical matcher that is not a Module" do
    it "is refused under a different reason" do
      matcher = ->(error) { error.message == "x" }
      terminal_errors.add(matcher, reason: :first)

      expect { terminal_errors.add(matcher, reason: :second) }
        .to raise_error(ArgumentError, /already declared terminal as :first/)
    end
  end

  describe "an identical matcher" do
    before { terminal_errors.add(broad, reason: :first) }

    it "is refused under a different reason" do
      expect { terminal_errors.add(broad, reason: :second) }
        .to raise_error(ArgumentError, /already declared terminal as :first/)
    end

    it "is accepted under the same reason, declared once" do
      terminal_errors.add(broad, reason: :first)

      expect(terminal_errors.to_a).to eq([broad])
    end
  end
end
