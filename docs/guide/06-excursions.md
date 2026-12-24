# 6. Excursions: driving sub-journeys

`excurse` is how a journey drives another journey: the child runs on the parent's
own outfit, listeners see `excursion_started`/`excursion_ended`, the child registers
on the parent's live `Children` tree, and the drive is strict — a child snag
surfaces as this stage's snag, a child failure as its own failure
([ADR-0012](../adr/0012-excursions.md); what the owner may do about trouble is
[chapter 7](07-condition-handling.md)).

## The call forms

```ruby
excurse(NoteDrafting, transcript: @transcript)          # class form — preferred when the child takes args
excurse(AudioDownload.new(refs:, account_id:))        # bare form — a journey already built
excurse(:selection) { candidate_selection_maker.call(notes: @candidates) }   # named + deferred
```

- **Class and bare forms get a synthesized name** — the demodulized, underscored
  class (`:note_drafting`) — consulted on the provisioner *first*, so any
  excursion is provide-addressable in specs without explicit naming. The class form
  defers construction past that consult: when provided, `Klass.new` never runs.
- **Unprovided synthesized excursions fall through and drive the child** — never
  raise, even under the raise-on-unprovided test provisioner. The excursion is not
  itself a world reach; the child's own needs guard any actual one.
- **A named excursion is an ordinary need** (sugar for
  `need(:name) { excurse(…) }`): unprovided under test provisioning, it raises. It is
  what you reach for when the child's *class* is chosen at drive time, since the
  block defers construction past the provisioner consult — `provide selection:` swaps
  the result, `provide candidate_selection_maker:` swaps the strategy.
- Same-class excursions in one journey share a synthesized name — accepted; a site
  needing a different answer than another gives its excursion its own explicit name
  (the named form) instead of relying on the synthesized one.

## The `excursion` class macro: declaring a driver

`excursion` declares a **named way to drive a child** and defines the method that
does it. Three forms, and all three define `draft_note(…)`:

```ruby
excursion :draft_notes, NoteDrafting, purpose: :reconcile   # a class, plus fixed args
excursion def draft_note!(chapter) = …                     # a body, promoted
excursion(:draft_note) {|chapter| … }                      # the same, block form
```

```ruby
excursion :download_audio, AudioDownload

stage def fetch_audio
  references = EnclosureRef.deserialize(source_episodes, audio_store:)
  @download = download_audio(enclosure_refs: references, account_id:)
  self.files_fetched = @download.downloaded_files.length
end
```

The call site says what the child receives, and the driver hands back the child.
There is no `excurse(:name)` symbol form: a declaration *is* the verb.

**The ladder is the point.** A method grows until it deserves its own journey, and
the conversion should cost a declaration, not a rewrite of every call site:

```ruby
def draft_note(chapter) = …                       # 1. a method
excursion def draft_note!(chapter) = …            # 2. one stage, generated journey
excursion :draft_note, journey { … }                # 3. several stages, still inline
excursion :draft_note, NoteDrafting               # 4. its own file
```

`draft_note(chapter)` reads identically at every rung. Rung 1 returns what the
method returned and rungs 2–4 return the child, so there is exactly one adjustment,
at rung 2, and none after.

`journey { … }` yields an anonymous journey class, and slots wherever a class goes.
Name it when the receiver can't (`excurse(journey(:note_drafting) { … })`) —
an unnamed one synthesizes its address from where its body was written
(`:anonymous_podhost_journey_note_drafting_rb_14`), which moves the
moment the block changes lines and says nothing about what the child does.
`excursion` fills the name in from its own declaration when you leave it off.

**The bang pair is the ordinary one** ([ADR-0007](../adr/0007-the-mediation-convention.md)):
`draft_note!` is the body run inline in the parent — raw, directly callable,
which is what a unit spec wants — and `draft_note` is the same work driven as a
child through the seam. A promoted body stays on the class it was written in, so the
parent's ivars and helpers are still in reach at rung 2; they go away at rung 3,
where the body is genuinely another class's.

A promoted body's parameters become the generated journey's constructor keywords and
its declared snapshot members, and its sole stage takes the declaration name — so
`EpisodeImport::DraftNote` reads as itself in a log, a backtrace, and a stored
type.

**Arity decides the slot.** A call that passes nothing names one child: it fills
`@name` (declare it with `snapshot` to survive a boundary), is addressed under the
declaration name, and **rejoins** the existing child rather than starting a second.
The same resumability holds for a child left parked on a wait. A call that passes
arguments gets a fresh child each time, because `artwork_check(a)` and `artwork_check(b)`
are two children and one ivar cannot hold both. Want N runs of one class? A
detachment ([chapter 9](09-detachments.md)).

**A stage that is one drive declares itself as one**, the way `stage enact def` does
— and arity settles what it leaves behind:

```ruby
stage excursion def draft_notes! = …    # walks as :draft_notes, leaves @draft_notes
```

**Declare when the child is a fact about the class; excurse inline when it is a
decision made at drive time.** The second argument to `excursion` is always a literal
class, so there is no dynamic-target case to design for.

## Durable children: create, then drive

When a child is persisted and paid for, creating and driving it in one stage leaves
a crash window in which the child is orphaned — created, charged, unreachable by
resume — and retry buys a second one. Split across a boundary, with the id crossing
as a snapshot member:

```ruby
stage def open_reconciliation
  # The recorded child, else the one this run opened but never recorded,
  # found by the run's own id, else the first (its id read back from the store).
  @feed_reconciliation_id = recorded_id? ? recorded_feed_reconciliation&.id : opened_feed_reconciliation_id  # snapshot member
end

need(:feed_reconciliation_opened_earlier) { run_store.opened_by(id, account_id:) }

transact def open_feed_reconciliation!(episode_import_id:)    # receipt: :opened, :none or :mismatch
  outcome_of(run_maker.call(episode_import_id:))
end

stage def reconcile = review_notes(notes: @drafted_notes, feed_reconciliation: recorded_feed_reconciliation, account_id:)
```

The look in `:feed_reconciliation_opened_earlier` comes before the `transact`: a receipt reaches
the row only at the stage boundary, so a crash between creating the child and that
boundary loses the receipt, and the resumed stage finds the child again by its parent's id
instead of opening a second.

The stage that drives the child reads it back from the store by its recorded id, so
the first attempt and a run resumed in another process take the same path. The excursion
is rebuilt on every re-entry of that stage, so whatever it must know about the child (how
it ended, whether it ran) is read off the durable child's own record, never held in the
excursion. For most children the one-stage window is acceptable; for paid ones it is not.

## How it's tested

Provide the whole child under its (synthesized or declared) name — it never runs —
or let it run for real off its own provided needs:

```ruby
it "uses the drafting's notes" do
  provide note_drafting: instance_double(NoteDrafting, notes: [note], artwork_escalations: [])
  # …
end

it "drives the real child off provided needs" do
  provide(:transcript) { canned_transcript }   # the child's own need
  run.traverse!
  expect(run.drafting).to be_succeeded
end
```

`Klass.new(...).traverse!` inside a stage body is the anti-pattern: it drives the
child outside the outfit, invisible to listeners and un-provide-addressable. An adapter
or haven driving a private journey from a call it answers, with no stage in hand, is
not this: it wears `Journey.private_outfit`, derived from the ambient one
([ADR-0012](../adr/0012-excursions.md)).

## Pitfalls

| You wrote | Instead |
|---|---|
| `Klass.new(...).traverse!` in a stage | `excurse(Klass, ...)` |
| `excurse(AudioDownload.new(refs:))` when the child takes args | Class form — `excurse(AudioDownload, refs:)` — so a provide skips construction |
| A hand-rolled retry loop around a child | `excurse(Child, retries: n)` — a guide re-creates what a loop can only illegally re-drive ([chapter 8](08-guides.md)) |
| Creating a persisted child and excursing it in one stage | Create-and-assign, then excurse; snapshot the id ([ADR-0012](../adr/0012-excursions.md)) |
| One argument-free declared excursion expected to yield two children | An argument-free call is a single-occupant slot and rejoins; pass arguments, or use a detachment |
| `excursion :name, some_maker.call` — a target chosen at drive time | The second argument is always a literal class; that is the inline `excurse(:name) { … }` case |
| `excurse(journey { … })` | Name it — `excurse(journey(:name) { … })` — or the inline child cannot be provided over in a spec |
| A child whose constructor takes `conveyance:` via the class form | Reserved outfit keywords shadow it; build with the bare form |
