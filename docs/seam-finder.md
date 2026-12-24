# The seam finder

Rung 0 of [extracting an excursion](guide/19-extracting-an-excursion.md): it says whether a
run of consecutive stages is a chapter worth moving into a child, by reading the journey's
source. It never drives the journey, never fails, and nothing runs it in CI.

## The API

```ruby
puts Journeys::Journey::SeamFinder.seam(EpisodeImport, :fetch_artwork, :charge_for_summary)
Journeys::Journey::SeamFinder.candidates(EpisodeImport)   # every candidate window
```

With a window, `seam(klass, first, last)` answers a `Seam` for that window. Without one,
`candidates(klass)` slides windows of two to six consecutive stages over the itinerary
and answers those with no blocker and at most one product, fewest inputs first and, among
those, longest first (`lib/journeys/seam_finder.rb`).

## The report

```
EpisodeImport fetch_artwork..charge_for_summary
  inputs      @artwork_bytes @chapter_marks @cover_palette @feed_snapshot @transcript episode account_id
  product     @summary_text
  local       —
  reaches     charge_summary_minutes excurse note_repository summary_deferred_at
  blockers
    field write     summary_failure_kind
    self escape     ShowNoteLedger.new
```

- **inputs**: ivars the window reads that it doesn't write, or that an earlier stage
  writes, then the fields it reads. These become the child's members, or what the parent
  hands it through `rethread`.
- **product**: ivars the window writes that a later stage reads. One product is the
  shape [ADR-0026](adr/0026-every-input-and-output-is-named.md) asks for; more than one
  usually means the window is drawn in the wrong place.
- **local**: ivars written inside the window and read nowhere after it. These become the
  child's own.
- **reaches**: the needs, companions, enactments and excursions the window calls, and
  `excurse`.
- **blockers**, in the order you'd fix them:
  - *diversion out*: `stage :name` to a stage outside the window;
  - *field write*: a durable field assigned in the window, or `journey_assign_fields`;
  - *ending*: `fail!` in the window;
  - *self escape*: `self` handed to a call, named as the call (`ShowNoteLedger.new`);
  - *shared write*: an ivar assigned both inside and outside the window;
  - *dynamic access*: `send`, `public_send` or `instance_variable_get`/`set`.

[ADR-0045](adr/0045-a-chapter-leaves-as-a-held-excursion.md) says which of these the
move itself carries (field writes, self escapes) and which must be cleared first.

## How it reads a stage

It parses the class's source with Prism and, for each stage in the window, walks the
`def` behind it and, transitively, the `def` of every method of the class's own that the
stage sends to `self`. An enactment stage is read from its bang method, with the `docket`
written directly above it, because its payload lambda runs as part of the stage.

| Source | Read as |
|---|---|
| `@x` | reads `@x` |
| `@x = …` | writes `@x` |
| `@x ||= …`, `@x += …` | reads and writes `@x` |
| `need(:@x) { … }` | reads `@x`, and writes it as a memo (not a shared write) |
| `stage :name` | a diversion to `name` |
| `self.field = …` for a declared field, `journey_assign_fields` | a field write |
| a call of a declared need, companion, enactment or excursion | reaches it |
| a call with `self` among its arguments | a self escape |

## Limits

- **It reads the class body, not its ancestors.** A method a module contributes
  (`to_global_id`, `safe_emit`) isn't followed, so what it reads is invisible.
- **It can't see through a collaborator handed `self`.** It reports the call instead of
  guessing what the collaborator reads or writes.
- **Ordering inside the window is ignored.** An ivar read inside the window before the
  window writes it, and written before the window too, is an input; one only written
  inside is not.
- **It reads one class.** A subclass's overrides are read when the call names the
  subclass.
