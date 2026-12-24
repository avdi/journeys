# frozen_string_literal: true

require "spec_helper"

# The `enacted` register's value object: names, optional per-entry
# discriminators, and the time each handover happened (ADR-0006 — the register
# is a ledger).
RSpec.describe Journeys::Journey::EnactedLedger do
  subject(:ledger) { described_class.new }

  let(:noon) { "2026-07-25T12:00:00Z" }
  let(:one)  { "2026-07-25T13:00:00Z" }

  describe "a handover at the name level" do
    it "remembers the name" do
      ledger.record(:deliver, at: noon)
      expect(ledger.include?(:deliver)).to be(true)
    end

    it "remembers when it happened" do
      ledger.record(:deliver, at: noon)
      expect(ledger.at(:deliver)).to eq(noon)
    end

    it "knows nothing of a name never handed over" do
      expect(ledger.include?(:deliver)).to be(false)
      expect(ledger.at(:deliver)).to be_nil
    end

    it "normalizes a name to a string, so a Symbol matches after a round-trip" do
      ledger.record("deliver", at: noon)
      expect(ledger.include?(:deliver)).to be(true)
    end

    it "keeps the first departure time when the same name is handed over again" do
      ledger.record(:deliver, at: noon)
      ledger.record(:deliver, at: one)
      expect(ledger.at(:deliver)).to eq(noon)
      expect(ledger.names).to eq(["deliver"])
    end
  end

  describe "a handover at the entry level" do
    it "keeps one entry per discriminator" do
      ledger.record_entry(:store_canonical_item, 7, at: noon)
      ledger.record_entry(:store_canonical_item, 9, at: one)
      expect(ledger.entry_at(:store_canonical_item, 7)).to eq(noon)
      expect(ledger.entry_at(:store_canonical_item, 9)).to eq(one)
    end

    it "answers the bare name once any entry under it exists" do
      ledger.record_entry(:store_canonical_item, 7, at: noon)
      expect(ledger.include?(:store_canonical_item)).to be(true)
    end

    it "answers the bare name's time with the first entry under it" do
      ledger.record_entry(:store_canonical_item, 9, at: one)
      ledger.record_entry(:store_canonical_item, 7, at: noon)
      expect(ledger.at(:store_canonical_item)).to eq(one)
    end

    it "does not confuse one discriminator for another" do
      ledger.record_entry(:store_canonical_item, 7, at: noon)
      expect(ledger.entry?(:store_canonical_item, 9)).to be(false)
    end

    it "normalizes a discriminator to a string, the way `log` normalizes stage names" do
      ledger.record_entry(:charge, :weekly, at: noon)
      expect(ledger.entry?(:charge, "weekly")).to be(true)
    end

    it "counts the entries under a name, none for a name never handed over" do
      ledger.record_entry(:store_canonical_item, 7, at: noon)
      ledger.record_entry(:store_canonical_item, 9, at: one)
      expect(ledger.entry_count(:store_canonical_item)).to eq(2)
      expect(ledger.entry_count(:absent)).to eq(0)
    end

    it "counts no entry for a name-level handover" do
      ledger.record(:charge, at: noon)
      expect(ledger.entry_count(:charge)).to eq(0)
    end

    it "distinguishes a discriminated entry from a name-level one" do
      ledger.record(:charge, at: noon)
      expect(ledger.entry?(:charge, 7)).to be(false)
    end
  end

  describe "serialization" do
    it "renders a name-level entry as a name against its time" do
      ledger.record(:deliver, at: noon)
      expect(ledger.to_data).to eq("deliver" => noon)
    end

    it "renders a discriminated entry as a name against its own entries" do
      ledger.record_entry(:store_canonical_item, 7, at: noon)
      expect(ledger.to_data).to eq("store_canonical_item" => { "7" => noon })
    end

    it "round-trips through JSON" do
      ledger.record(:deliver, at: noon)
      ledger.record_entry(:store_canonical_item, 7, at: one)
      restored = described_class.from_data(JSON.parse(JSON.generate(ledger.to_data)))
      expect(restored).to eq(ledger)
    end

    it "reads a pre-ledger list of bare names as handovers with no time" do
      restored = described_class.from_data(%w[deliver])
      expect(restored.include?(:deliver)).to be(true)
      expect(restored.at(:deliver)).to be_nil
    end

    it "reads nothing as an empty ledger" do
      expect(described_class.from_data(nil)).to be_empty
    end
  end

  describe "a transact's answered handover" do
    it "records the answer beside the time at the name level" do
      ledger.record_answered(:open_ticket, nil, answer: 7, at: noon)
      expect([ledger.answered?(:open_ticket, nil), ledger.answer(:open_ticket, nil)]).to eq([true, 7])
      expect(ledger.at(:open_ticket)).to eq(noon)
      expect(ledger.to_data).to eq("open_ticket" => [noon, 7])
    end

    it "records one answer per discriminator at the entry level" do
      ledger.record_answered(:relaunch_chunk, 3, answer: 30, at: noon)
      ledger.record_answered(:relaunch_chunk, 4, answer: 40, at: one)
      expect([ledger.answer(:relaunch_chunk, 3), ledger.answer(:relaunch_chunk, 4)]).to eq([30, 40])
      expect(ledger.entry_at(:relaunch_chunk, 4)).to eq(one)
      expect(ledger.entry_count(:relaunch_chunk)).to eq(2)
      expect(ledger.to_data).to eq("relaunch_chunk" => { "3" => [noon, 30], "4" => [one, 40] })
    end

    it "keeps the first answer and time when the address is answered again" do
      ledger.record_answered(:relaunch_chunk, 3, answer: 30, at: noon)
      ledger.record_answered(:relaunch_chunk, 3, answer: 99, at: one)
      expect([ledger.answer(:relaunch_chunk, 3), ledger.entry_at(:relaunch_chunk, 3)]).to eq([30, noon])
    end

    it "asks the name level for a nil discriminator, never some entry under the name" do
      ledger.record_answered(:relaunch_chunk, 3, answer: 30, at: noon)
      expect(ledger.left?(:relaunch_chunk, nil)).to be(false)
      expect(ledger.answered?(:relaunch_chunk, nil)).to be(false)
      expect(ledger.left?(:relaunch_chunk, 3)).to be(true)
    end

    it "is no answer for a handover recorded with none" do
      ledger.record_entry(:relaunch_chunk, 3, at: noon)
      expect([ledger.left?(:relaunch_chunk, 3), ledger.answered?(:relaunch_chunk, 3)]).to eq([true, false])
      expect(ledger.answer(:relaunch_chunk, 3)).to be_nil
    end

    it "answers every answered entry under a name, at either level, skipping one with no answer" do
      ledger.record_answered(:relaunch_chunk, 3, answer: 30, at: noon)
      ledger.record_entry(:relaunch_chunk, 4, at: noon)
      ledger.record_answered(:relaunch_chunk, nil, answer: 7, at: one)
      expect(ledger.answers_under(:relaunch_chunk)).to contain_exactly(30, 7)
      expect(ledger.answers_under(:open_ticket)).to eq([])
    end

    it "round-trips through JSON at both levels, beside bare times under one name" do
      ledger.record_answered(:open_ticket, nil, answer: "contended", at: noon)
      ledger.record_entry(:relaunch_chunk, 2, at: noon)
      ledger.record_answered(:relaunch_chunk, 3, answer: { "launched" => 3, "partial" => true }, at: one)
      restored = described_class.from_data(JSON.parse(JSON.generate(ledger.to_data)))
      expect(restored).to eq(ledger)
      expect(restored.answer(:relaunch_chunk, 3)).to eq("launched" => 3, "partial" => true)
      expect(restored.answered?(:relaunch_chunk, 2)).to be(false)
      expect(restored.entry_at(:relaunch_chunk, 2)).to eq(noon)
      expect(restored.answer(:open_ticket, nil)).to eq("contended")
    end
  end

  describe "the whole register" do
    it "lists the names handed over" do
      ledger.record(:deliver, at: noon)
      ledger.record_entry(:store_canonical_item, 7, at: one)
      expect(ledger.names).to contain_exactly("deliver", "store_canonical_item")
    end

    it "is empty until something is handed over" do
      expect(ledger).to be_empty
    end

    it "detaches a copy, so a snapshot's ledger cannot be written through" do
      ledger.record(:deliver, at: noon)
      copy = ledger.dup
      copy.record(:other, at: one)
      expect(ledger.include?(:other)).to be(false)
    end
  end
end
