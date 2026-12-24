# frozen_string_literal: true

require "spec_helper"

# An address is "this one, of that kind" (ADR-0038): a name, and optionally the
# instance that says which ask, handover, or checkpoint it is. These examples
# pin its one conversion, its written form, and the rules every construction
# path shares.
RSpec.describe Journeys::Journey::Address do
  let(:need) { Journeys::Journey::Need }
  let(:effect) { Journeys::Journey::Effect }
  let(:checkpoint) { Journeys::Journey::Checkpoint }

  ulid = "01J9ZQ4X7KTRV3M8ND2WYHB5CE"

  describe ".coerce" do
    {
      [:now] => [:now, nil],
      [:now, 3] => [:now, 3],
      [:now, "dedup_pass"] => [:now, "dedup_pass"],
      %i[now dedup_pass] => [:now, "dedup_pass"],
      ["now"] => [:now, nil],
      ["now[3]"] => [:now, 3],
      ["now[dedup_pass]"] => [:now, "dedup_pass"],
      ["now[3.2]"] => [:now, "3.2"],
      ["now", 3] => [:now, 3],
      ["now[#{ulid}]"] => [:now, ulid],
    }.each do |args, (name, instance)|
      it "reads #{args.inspect} as #{Journeys::Journey::Need.new(name:, instance:)}" do
        expect(need.coerce(*args)).to eq(need.new(name:, instance:))
      end
    end

    it "passes an address of its own kind through untouched" do
      address = need[:now, 3]

      expect(need.coerce(address)).to equal(address)
    end

    it "passes every kind through the base class untouched" do
      [need[:x], effect[:x], checkpoint[:x]].each do |address|
        expect(described_class.coerce(address)).to equal(address)
      end
    end

    it "builds the receiving kind" do
      expect(need.coerce("now[3]")).to be_an_instance_of(need)
      expect(effect.coerce(:store_canonical_item, 4711)).to be_an_instance_of(effect)
      expect(checkpoint.coerce("a_merge[two_contested]")).to be_an_instance_of(checkpoint)
    end

    it "builds a bare base address too" do
      expect(described_class.coerce(:x)).to be_an_instance_of(described_class)
    end

    it "never converts one kind into another" do
      expect { need.coerce(effect[:x]) }.to raise_error(ArgumentError, /Effect :x is not of kind Need/)
      base = described_class[:x]
      expect { need.coerce(base) }.to raise_error(ArgumentError, /Address :x is not of kind Need/)
      expect { checkpoint.coerce(need[:x]) }
        .to raise_error(ArgumentError, /Need :x is not of kind Checkpoint/)
    end

    it "never parses a single Symbol" do
      expect { need.coerce(:"now[3]") }.to raise_error(ArgumentError, /lowercase snake_case/)
    end

    it "refuses an explicit nil instance" do
      expect { need.coerce(:now, nil) }.to raise_error(ArgumentError, /may not be nil; omit it/)
    end

    [[], [:a, 1, 2], [[:now, 3]], [42], [nil]].each do |args|
      it "refuses the shape #{args.inspect}" do
        expect { need.coerce(*args) }.to raise_error(ArgumentError, /takes a name, a name and an instance/)
      end
    end

    it "names only the classes of a refused shape" do
      expect { need.coerce(:now, "secret", 2) }.to raise_error(ArgumentError) {|error|
        expect(error.message).to end_with("(got Symbol, String, Integer)")
        expect(error.message).not_to include("secret")
      }
    end
  end

  describe "construction" do
    it "accepts the positional, keyword, and bare forms" do
      expect(need[:now, 3]).to eq(need.new(name: :now, instance: 3))
      expect(need[:now].instance).to be_nil
      expect(need["now", 3]).to eq(need[:now, 3])
    end

    it "validates through #with" do
      expect(need[:now, 3].with(instance: :y).instance).to eq("y")
      expect { need[:now].with(instance: "42") }.to raise_error(ArgumentError, /may not be all digits/)
    end

    it "validates through .new" do
      expect { need.new(name: :now, instance: "42") }.to raise_error(ArgumentError, /may not be all digits/)
    end
  end

  describe "rejected instances" do
    {
      0 => /an Integer instance is positive/,
      -1 => /an Integer instance is positive/,
      "42" => /may not be all digits/,
      :"42" => /may not be all digits/,
      "a b" => /may not contain \[, \] or whitespace/,
      "a b" => /may not contain \[, \] or whitespace/,
      "a]" => /may not contain \[, \] or whitespace/,
      "a[b" => /may not contain \[, \] or whitespace/,
      "a\tb" => /may not contain \[, \] or whitespace/,
      "a\nb" => /may not contain \[, \] or whitespace/,
      "a​b" => /may not contain control or invisible formatting characters/,
      "a\u0000b" => /may not contain control or invisible formatting characters/,
      "a\eb" => /may not contain control or invisible formatting characters/,
      "a\xFFb" => /an instance must be validly encoded/,
      "" => /may not be empty/,
      3.0 => /an instance is a positive Integer, a String, or a Symbol/,
      true => /an instance is a positive Integer, a String, or a Symbol/,
      [1] => /an instance is a positive Integer, a String, or a Symbol/,
    }.each do |instance, rule|
      it "refuses #{instance.inspect}" do
        expect { need.coerce(:now, instance) }.to raise_error(ArgumentError, rule)
      end
    end

    it "names the kind and the name in the message" do
      expect { need.coerce(:now, 0) }.to raise_error(ArgumentError, /\ANeed :now: .* \(got 0\)\z/)
    end

    it "describes a refused String instance without repeating its text" do
      expect { need.coerce(:now, "secret]") }.to raise_error(ArgumentError) {|error|
        expect(error.message).to end_with("(got a String of 7 characters)")
        expect(error.message).not_to include("secret")
      }
    end

    it "names only the class of an instance of the wrong type" do
      expect { need.coerce(:now, ["secret"]) }.to raise_error(ArgumentError) {|error|
        expect(error.message).to end_with("(got an instance of Array)")
        expect(error.message).not_to include("secret")
      }
    end
  end

  describe "rejected written forms" do
    {
      "now[007]" => /written without leading zeros/,
      "now[0]" => /written without leading zeros/,
      "now[]" => /may not be empty/,
      "now[ ]" => /may not contain \[, \] or whitespace/,
      "now[a][b]" => /is not a written address/,
      "now[a" => /is not a written address/,
      "now]" => /is not a written address/,
      "now[3] " => /is not a written address/,
      "now[3]\n" => /is not a written address/,
      "now[a\xFFb]" => /a written address must be validly encoded/,
      "now[a​b]" => /may not contain control or invisible formatting characters/,
      " now" => /lowercase snake_case/,
      "now\n" => /lowercase snake_case/,
      "" => /lowercase snake_case/,
    }.each do |written, rule|
      it "refuses #{written.inspect}" do
        expect { need.coerce(written) }.to raise_error(ArgumentError, rule)
      end
    end

    it "describes a refused written address without repeating its text" do
      ["now[secret][x]", "now[secret​]", "now[0042]"].each do |written|
        expect { need.coerce(written) }.to raise_error(ArgumentError) {|error|
          expect(error.message).to match(/\(got a String of \d+ characters\)\z/)
          expect(error.message).not_to include("secret")
          expect(error.message).not_to include("0042")
        }
      end
    end
  end

  describe "rejected names" do
    %i[@x x! x? X].push(:"").each do |name|
      it "refuses #{name.inspect}" do
        expect { need.coerce(name) }.to raise_error(ArgumentError, /\ANeed: a name is lowercase snake_case/)
      end
    end

    it "refuses a name that is not validly encoded" do
      expect { need.new(name: "a\xFFb") }.to raise_error(ArgumentError, /a name must be validly encoded/)
    end

    it "refuses a name that is neither Symbol nor String" do
      expect { need.new(name: 42) }.to raise_error(ArgumentError, /a name is a Symbol or a String/)
      expect { need.new(name: nil) }.to raise_error(ArgumentError, /a name is a Symbol or a String/)
    end

    it "describes a refused name by its class and length, never its text" do
      expect { need.coerce("Re: Q3 numbers") }.to raise_error(ArgumentError) {|error|
        expect(error.message).to end_with("(got a String of 14 characters)")
        expect(error.message).not_to include("Q3")
      }
      expect { need.coerce(:"a b", 3) }
        .to raise_error(ArgumentError, /\(got a Symbol of 3 characters\)\z/)
      expect { need.new(name: 42) }.to raise_error(ArgumentError, /\(got an instance of Integer\)\z/)
    end

    it "describes a refused Symbol instance as a Symbol" do
      expect { need.coerce(:now, :"two words") }
        .to raise_error(ArgumentError, /\(got a Symbol of 9 characters\)\z/)
    end

    it "refuses brackets in a two-argument String name" do
      expect { need.coerce("now[3]", 4) }.to raise_error(ArgumentError, /lowercase snake_case/)
    end
  end

  describe "the written form" do
    it "spells a bare name and a name with an instance" do
      expect(need[:now].to_s).to eq("now")
      expect(need[:now, 3].to_s).to eq("now[3]")
    end

    [
      ["Need", "now"],
      ["Need", "now[3]"],
      ["Need", "now[3.2]"],
      ["Need", "now[dedup_pass]"],
      ["Need", "now[#{ulid}]"],
      ["Need", "now[-1]"],
      ["Need", "now[+3]"],
      ["Need", "now[1]"],
      ["Checkpoint", "a_merge[two_contested]"],
      ["Effect", "store_canonical_item[4711]"],
    ].each do |kind, written|
      it "round-trips #{kind} #{written}" do
        address = Journeys::Journey.const_get(kind).coerce(written)

        expect(address.to_s).to eq(written)
        expect(address.class.coerce(address.to_s)).to eq(address)
      end
    end
  end

  describe "Checkpoint" do
    it "refuses an Integer instance on every path" do
      rule = /a checkpoint's instance names a scenario, never a number/

      expect { checkpoint.coerce(:a, 3) }.to raise_error(ArgumentError, rule)
      expect { checkpoint.coerce("a[3]") }.to raise_error(ArgumentError, rule)
      expect { checkpoint[:a, 3] }.to raise_error(ArgumentError, rule)
      expect { checkpoint[:a, "x"].with(instance: 3) }.to raise_error(ArgumentError, rule)
    end

    it "checks the name before the instance" do
      expect { checkpoint.new(name: "BAD", instance: 3) }
        .to raise_error(ArgumentError, /a name is lowercase snake_case/)
    end

    it "words the Integer refusal alike on every path" do
      message = "Checkpoint :a: a checkpoint's instance names a scenario, never a number (got 3)"

      expect { checkpoint.coerce(:a, 3) }.to raise_error(ArgumentError, message)
      expect { checkpoint.coerce("a[3]") }.to raise_error(ArgumentError, message)
    end

    it "accepts a named scenario" do
      expect(checkpoint.coerce(:a, :two_contested).instance).to eq("two_contested")
    end

    it "leaves Integer instances to needs and effects" do
      expect(need[:a, 3].instance).to eq(3)
      expect(effect[:a, 3].instance).to eq(3)
    end
  end

  # An effect's instance is its handover's key in the enacted ledger, which
  # writes a `unique_by:` discriminator as text; a String spelling a positive
  # integer the way `to_s` prints it reads back as that Integer.
  describe "Effect" do
    it "takes a discriminator's ledger key as its instance" do
      {
        4711 => 4711, "4711" => 4711, :vision => "vision", 0 => "0", -3 => "-3",
        "007" => "007", "" => "", "a b" => "a b",
      }.each do |discriminator, instance|
        expect(effect[:x, discriminator].instance).to eq(instance), "for #{discriminator.inspect}"
      end
    end

    it "holds a String instance frozen" do
      expect(effect[:x, :vision].instance).to be_frozen
      expect(effect[:x, +"a b"].instance).to be_frozen
    end

    it "keeps an invalidly encoded discriminator as given" do
      broken = "a\xFFb"

      expect(effect[:x, broken].instance).to eq(broken)
    end

    it "is equal for two discriminators exactly when the ledger keys them alike" do
      [[7, "7"], [:a, "a"], [0, "0"], [-1, "-1"]].each do |one, other|
        expect(effect[:x, one]).to eq(effect[:x, other]), "#{one.inspect} vs #{other.inspect}"
      end
      [["07", 7], %w[a A]].each do |one, other|
        expect(effect[:x, one]).not_to eq(effect[:x, other]), "#{one.inspect} vs #{other.inspect}"
      end
    end

    it "accepts every String, Integer and Symbol a discriminator can be" do
      ["", " ", "a]b", "a\tb", 0, -9, 2**70, :"", :"a b"].each do |discriminator|
        expect { effect[:x, discriminator] }.not_to raise_error
      end
    end

    # [pin]
    it "refuses anything else, describing it by class" do
      [1.5, Object.new].each do |discriminator|
        expect { effect[:x, discriminator] }
          .to raise_error(ArgumentError, /an instance of #{discriminator.class}\)\z/)
      end
    end

    ["x[0]", "x[007]", "x[]", "x[a b]", "x[-3]", "store_canonical_item[4711]"].each do |written|
      it "round-trips #{written} through the written form" do
        address = effect.coerce(written)

        expect(address.to_s).to eq(written)
        expect(effect.coerce(address.to_s)).to eq(address)
      end
    end

    it "addresses a bracketed instance by the two-argument form alone" do
      address = effect.coerce(:x, "a]b")

      expect(address.instance).to eq("a]b")
      expect { effect.coerce(address.to_s) }.to raise_error(ArgumentError, /not a written address/)
    end

    # [pin]
    it "keeps the name grammar, withholding a refused name" do
      expect { effect[:"Bad Name"] }.to raise_error(ArgumentError) {|error|
        expect(error.message).to include("a name is lowercase snake_case")
        expect(error.message).not_to include("Bad Name")
      }
    end

    # [pin]
    it "reports a String instance by length" do
      expect(effect[:x, "a@b.c"].reported).to eq("x[<a String of 5 characters>]")
    end

    # [pin]
    it "leaves Need, Checkpoint and Address on the instance grammar" do
      [need, checkpoint, described_class].product(["4711", 0, "a b"]).each do |kind, instance|
        expect { kind[:x, instance] }.to raise_error(ArgumentError), "#{kind} #{instance.inspect}"
      end
    end
  end

  describe "value semantics" do
    it "equals and hashes alike however it was spelled" do
      expect(need[:now, 3]).to eq(need.coerce("now[3]"))
      expect(need[:now, 3]).to eql(need.coerce("now[3]"))
      expect(need[:now, 3].hash).to eq(need.coerce("now[3]").hash)
      expect({ need[:now, 3] => :found }[need.coerce(:now, 3)]).to eq(:found)
    end

    it "keeps kinds apart" do
      expect(need[:now]).not_to eq(effect[:now])
      expect(described_class[:now]).not_to eq(need[:now])
      expect({ need[:now] => :need, effect[:now] => :effect, described_class[:now] => :base }.size).to eq(3)
    end

    it "is frozen, and so is a String instance it was handed unfrozen" do
      address = need.coerce(:now, +"x")

      expect(address).to be_frozen
      expect(address.instance).to be_frozen
    end
  end

  describe ".parts" do
    it "gives an address's name and instance" do
      expect(described_class.parts(need[:a, 3])).to eq([:a, 3])
      expect(described_class.parts(need[:a])).to eq([:a, nil])
    end

    it "reads a Symbol or String as a bare name without checking the grammar" do
      expect(described_class.parts(:"Not A Need")).to eq([:"Not A Need", nil])
      expect(described_class.parts("x[3]")).to eq([:"x[3]", nil])
    end
  end

  describe "#covers?" do
    it "covers every instance for a bare address and one for an instanced address" do
      expect(need[:x].covers?(need[:x, 3])).to be(true)
      expect(need[:x].covers?(need[:x])).to be(true)
      expect(need[:x, 3].covers?(need[:x, 3])).to be(true)
      expect(need[:x, 3].covers?(need[:x, 4])).to be(false)
      expect(need[:x, 3].covers?(need[:x])).to be(false)
      expect(need[:x].covers?(need[:y, 3])).to be(false)
    end

    it "compares names and instances alone, so another kind spelled alike is covered" do
      expect(need[:x, 3].covers?(effect[:x, 3])).to be(true)
    end
  end

  describe "#matches_exactly?" do
    it "matches a bare address only to bare, and an instanced one only to its instance" do
      expect(need[:x].matches_exactly?(need[:x])).to be(true)
      expect(need[:x].matches_exactly?(need[:x, 3])).to be(false)
      expect(need[:x, 3].matches_exactly?(need[:x, 3])).to be(true)
      expect(need[:x, 3].matches_exactly?(need[:x])).to be(false)
      expect(need[:x].matches_exactly?(need[:y])).to be(false)
    end
  end

  describe "#reported" do
    it "reported prints :x, x[3], and a String instance by its length only" do
      expect(need[:x].reported).to eq(":x")
      expect(need[:x, 3].reported).to eq("x[3]")
      expect(need[:x, "a@b.c"].reported).to eq("x[<a String of 5 characters>]")
    end

    it "reported prints a Symbol instance, held as a String, by its length only" do
      expect(need[:x, :draft_one].reported).to eq("x[<a String of 9 characters>]")
    end
  end

  describe "#printed and #inspect" do
    it "printed writes the address, a String instance by its length only" do
      expect(need[:x].printed).to eq("x")
      expect(need[:x, 3].printed).to eq("x[3]")
      expect(effect[:x, "a@b.c"].printed).to eq("x[<a String of 5 characters>]")
    end

    it "inspects as printed, never showing a String instance" do
      expect(effect[:x, "a@b.c"].inspect).to eq("#<Effect x[<a String of 5 characters>]>")
      expect(need[:x, 3].inspect).to eq("#<Need x[3]>")
      expect(effect[:x, "a@b.c"].pretty_inspect).not_to include("a@b.c")
    end
  end

  describe "#reported_call" do
    it "prints the call as written, a String instance by its length only" do
      expect(need[:x].reported_call(:fail_at)).to eq("fail_at(:x)")
      expect(need[:x, 3].reported_call(:provide)).to eq("provide(:x, 3)")
      expect(need[:x, "a@b.c"].reported_call(:fail_at)).to eq("fail_at(:x, <a String of 5 characters>)")
    end

    it "appends an option after the address" do
      called = need[:x, 3].reported_call(:fail_at, "after_effect: true")

      expect(called).to eq("fail_at(:x, 3, after_effect: true)")
    end
  end

  describe "a minted Need" do
    let(:need) { Journeys::Journey::Need }
    let(:minted) { need.minted(:roll, 3) }

    it "answers minted?, as the address of a fresh ask" do
      expect(minted).to be_minted
      expect(described_class.minted?(minted)).to be(true)
    end

    it "is equal to, and hashes with, the address a spec writes" do
      expect(minted).to eq(need[:roll, 3])
      expect(minted).to eql(need[:roll, 3])
      expect({ need[:roll, 3] => :pinned }[minted]).to eq(:pinned)
    end

    it "prints as the written address" do
      expect([minted.to_s, minted.inspect]).to eq(["roll[3]", "#<Need roll[3]>"])
      expect(minted.to_h).to eq(name: :roll, instance: 3)
    end

    it "keeps its mark through coerce and a bare with, and drops it through with(changes)" do
      expect(need.coerce(minted)).to be_minted
      expect(minted.with).to be_minted
      expect(minted.with(instance: 4)).not_to be_minted
    end

    it "refuses a Marshal round-trip, where an unminted Need survives one" do
      expect(Marshal.load(Marshal.dump(need[:roll, 3]))).to eq(need[:roll, 3])
      expect { Marshal.load(Marshal.dump(minted)) }.to raise_error(FrozenError)
    end

    it "is the only kind of address that answers minted?" do
      written = [need[:roll, 3], need.coerce("roll[3]"), need.coerce(:roll, 3),
                 need.new(name: :roll, instance: 3)]

      expect(written).to all(satisfy { !_1.minted? })
      expect(described_class.minted?(:roll)).to be(false)
    end
  end
end
