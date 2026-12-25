# ADR-0036 — A long journey may be long

**Status:** accepted; amended 2026-10 (journey classes are exempt from size counts by name, in the
linter configuration)

## Context

A journey whose story has many chapters grows a long class body. `EpisodeImport` passed
500 lines, more than twice the 220 that `Metrics/ClassLength` reports at. Length alone
pushed toward splitting it, and each way of splitting cost more than the length it removed.

**Mixins.** Moving methods into modules and including them is what Ruby reaches for.
[ADR-0025](0025-delegation-over-module-extraction.md) already calls it a fig leaf: the
methods still share one object's ivars, namespace and invariants, so a reader holds as
much in mind as before. `EpisodeImport`'s `ItemValidation` and `ProviderEndings` are that
shape.

**Segments as subclasses.** A segment was a named part of the journey, kept in a file of
its own, that the journey *became* while its itinerary walked the segment's stages. Each
segment was a direct subclass of its journey. Ruby can't change an object's class, so each
stage ran on an instance of the segment carrying a copy of the journey's ivars, which were
copied back once the stage ended. Two self-review rounds kept finding leaks:

- A subclass inherits everything, so the rules about what a segment may declare grew into
  a fourteen-entry blocklist. Each round found an entry missing: `extend`, a restore path
  that ran a segment alone, a copy checked by keys only, declarations left unsealed.
- The copy left the journey's own state stale while a stage ran, so a mid-stage write had
  to be refused.

**Segments by composition.** A segment became a plain class holding a reference to its
journey and reaching journey state only through accessors, by way of delegator methods
generated when the segments resolved. Its instance was frozen and built fresh for each
stage. A resolve-time bytecode audit refused ivar use, a cop gave earlier warning, and an
opt-in copying mode served a pure-move extraction step. The design closed the class side
by construction. The instance side then needed:

- a delegator surface built by method owner, because a name-based one misses journey
  helpers that share a Kernel name (`log`, `format`, `select`);
- an "actor" concept for the blocks that rebind `self`;
- parent-first resolution for subclasses;
- a list of reserved names;
- error translation at every place a segment instance runs.

Two more designs were set aside before being built:

- **Binding a module's methods onto the journey** (`UnboundMethod#bind_call`) was too
  clever, and hostile to the JIT.
- **Moving every segment's methods onto the journey** gives up the encapsulation that was
  the point.

The composition design was half built when it was set aside: the strict core, specified
and green, without the copying mode or its documentation. Every step had added machinery
whose only job was to let one class body sit in several files.

## Decision

**A journey's class body may be as long as its story.** Length is not a reason to split
a journey.

- The itinerary is the table of contents, and the stepdown order (stages, then needs, then
  enactments, then excursions) keeps a long body navigable.
- A linter's size counts (a class-length cop, a too-many-methods or
  too-many-instance-variables smell) do not apply to a journey. A project exempts its
  journey classes from them by name or path in the linter's configuration, never by
  switching a count off for the whole codebase, and checks that the exemption lists
  exactly its journeys. A count never decides where a journey splits; reading its
  itinerary for a real seam does.
- Split along a seam the code already has:
  - **An excursion** ([chapter 6](../guide/from-scratch/08-excursions.md)) for a section that takes a
    value in and hands a product back. It is a child journey with its own stages, needs and
    effects, testable alone.
  - **A named collaborator** ([ADR-0025](0025-delegation-over-module-extraction.md)) for
    something that holds state and enforces rules.
- Don't split a journey with mixins that relocate its methods, with subclasses of the
  journey, or with any device whose purpose is only to spread one class body across files.

## Consequences

- A long journey stays one file. Its reader navigates by the itinerary and by stage name;
  a section that wants to leave becomes an excursion and earns its own file that way.
- Extracting excursions gets the effort segments were taking. A section qualifies when its
  inputs and its product can be named; one that writes the run's own fields throughout
  stays.
- Segments are on ice, not refuted. The composition plan, its review and the built branch
  are recorded in the project's design notes; reopening it resumes from there.
- The haven design ([ADR-0034](0034-a-journey-is-durable-where-its-class-has-a-haven.md),
  [ADR-0035](0035-the-activerecord-haven.md)) was worked out to make segments durable. It
  stands on its own and stays.
