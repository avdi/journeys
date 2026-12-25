# ADR-0045 — A chapter leaves its journey as a held excursion, in one move

**Status:** accepted

## Context

[ADR-0036](0036-a-long-journey-may-be-long.md) lets a long journey be long, and names
the excursion ([ADR-0012](0012-excursions.md)) as the seam a chapter leaves by when one
of its chapters has a life of its own. This ADR says how a chapter makes that move.

The path was settled by doing it once, on `EpisodeImport`'s cover-artwork chapter
(`read_artwork`, `record_deferred_artwork`, `charge_for_summary`), which became
`EpisodeImport::ArtworkReading`. What that move cost:

- **Parent specs: 41 of 412 examples failed**, each at a line that named a moved stage
  or the pass's column. Renaming a moved stage to `read_artwork`, the stage that now
  drives the child, fixed 29. Two were lists of names. Five wrote a stored pass into its
  old column, and now nest it in the child's snapshot. Three needed the run stopped
  *inside* the chapter; each snags the child at one of its effects and resumes from
  there. One stand-in pass had to answer the child's later stages too, because the
  driving stage runs the whole child. One expected a resumed run to offer the charge
  again for the ledger to elide; a child that already arrived isn't driven again, so
  nothing is offered.
- **Assertions on the chapter's enactments and needs: none changed.** `have_enacted`,
  `provide`, `passthrough` and `fail_at` name a crossing by its bare name, and the
  parent's provisioner and enactor are threaded into the child, so the 21
  `have_enacted` lines on `charge_summary_quota` and `record_deferred_artwork` stand as
  they were.
- **Parent code: one table.** `RunStanding::PHASE_BY_STAGE` maps a stored stage to a
  phase and reads any stage it doesn't name as `underway`, so nothing failed when the
  moved stages left the itinerary. Only a search found it.
- **Stored runs: one column.** The child is held by value in a new member, so the pass's
  old column gave way to the child's.
- **Guards: coarser.** The parent's row is written, and its optimistic version checked,
  at the parent's boundaries; the child's stages aren't the parent's boundaries.

A *hosted* child, whose stages, ledger and record the parent would borrow until a later
deploy, would have kept those 41 examples and that column unchanged. It would have
needed an expanded itinerary, a snapshot folded flat both ways, a ledger delegated to
the parent, child boundaries written through the parent's scribe, collision refusals and
bench support. Against one ordinary PR, that's a framework feature bought to avoid a
rename.

## Decision

**A chapter leaves its journey in one move, as a child held by value; the move is an
ordinary change with its specs, and stored runs are drained, not translated.**

### The rungs

0. **Pick the chapter.** `bundle exec rake "app:journeys:seams[Klass,first..last]"` reports a
   window's inputs, product, locals, what it reaches, and its blockers
   ([the seam finder](../guide/advanced/13-decomposition.md#the-seam-finder)). It's advice, never lint.
1. **Clear what the move can't carry**, inside the one journey: a diversion to a stage
   outside the window, an ivar written both inside and outside it, and an ending the
   parent would have to interpret ([ADR-0014](0014-a-childs-trouble-is-the-owners-to-interpret.md)).
   A field write and `self` handed to a collaborator move with the chapter: the stage
   that drives the child writes the field after the drive, and the child takes the
   parent as an input.
2. **Move it.** The chapter becomes a child class; the parent holds it in a by-value
   snapshot member and drives it from one stage. Parent specs that named a moved stage
   name the driving stage; parent code that named one is found by search and covered by
   a spec tying it to the itinerary. One PR.
3. **Its own specs**, when wanted: examples about the chapter's internals move to the
   child's spec. Nothing counts what's left in the parent's.

Rungs 4 and 5, a durable child lodged in its parent's row and then in a table of its
own, are a [draft](DRAFT-excursion-extraction-path.md): no chapter has needed either.

### A held child

The child is held, not rebuilt: assigned to its member before it's driven, so a snag
leaves the same child for the retry to redrive and the parent's next boundary writes it.
Its inputs that mustn't persist (episode content, the parent itself) aren't members; the
parent hands them in through the child's `rethread` on every drive. A child that already
arrived isn't driven again. It's driven `on_error: :propagate`, so its trouble is the
driving stage's own.

```ruby
stage def read_artwork
  reading = @artwork_reading ||= ArtworkReading.new
  unless reading.journey_finished?
    excurse(reading.rethread(run: self, pass_input: summary_pass_input), on_error: :propagate)
  end
  self.summary_failure_kind = reading.artwork_reading.last_summary_failure_kind
end
```

`EpisodeImport#read_artwork`, `ArtworkReading#summary_pass` and
`FeedReconciliation#apply_results` hold their children this way.

### One rule for a held child: its parent's boundaries

A held child is written **and checked** only at its parent's boundaries:

- a process killed partway through the child resumes it from the parent's last write,
  ledger included, so an enactment that landed may run again;
- the parent's optimistic version, a purge relabeling its row, and its plan's subscription
  read are checked when the parent enters the driving stage, not between the child's
  stages.

So every effect a held child hands over must be safe where it lands: idempotent at the
store (a usage charge is replayed by its source and reason; a deferral marks only rows
not yet marked), and, where it mustn't land after the parent ended, claimed against the
parent itself (`StandingWrites.held_by(run)`, as `RunEpisodeLedger` is). An effect that
can be neither needs a durable child (rung 4).

### Stored runs are drained

The move changes the stored shape. It deploys when no run is in flight from the
chapter's first stage through the last stage that reads its product; a run parked
there would restore without the product. That's one count over the run table's `stage`
column, written for the deploy. No translation step reads old snapshots into the new
shape.

### The bench keeps bare names

A child's needs and enactments are crossed under their bare names, as the parent's were,
so assertions on them survive the move. A qualified address (`artwork_reading/…`) is only
for telling apart two children of one parent that share a name, and is built when that
first happens.

## Consequences

- A journey that never extracts pays nothing.
- The move is one reviewable change, sized by the rename. The suite lists every spec
  reference to a moved stage; search lists the rest.
- A held child is the normal place to stop. It has its own file, names, ledger and specs;
  its state rides its parent's row.
- Moving a chapter coarsens the parent's guards over it, and the move's review checks
  each effect the child hands over against the rule above.
- The hold-and-rethread idiom is hand-written per child. A declaration for it is in the
  [draft](DRAFT-excursion-extraction-path.md).

## Rejected alternatives

- **Hosting the child first.** Rejected above: it buys an unchanged rename at the cost of
  a framework feature, and its stage-by-stage boundaries would only postpone the coarser
  guards.
- **Translating stored runs (`formerly_hosted`).** A drain does the same job with a query.
- **A census task** counting specs and code that still name a hosted stage. The suite
  already fails on every spec that does; a lookup table that falls back is better held
  to the itinerary by its own spec.
- **Qualified names in the bench journal by default.** They'd have broken every one of
  the 21 `have_enacted` lines that survived the move.
