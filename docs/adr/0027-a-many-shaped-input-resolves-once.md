# ADR-0027 — A many-shaped input resolves once, into a class family

**Status:** accepted

## Context

Some inputs are legitimately many-shaped. A slot's kind may be declared as a class,
an array notation, a serializable class, or something already archetype-shaped.
`Walk#continue(expect:)` takes a stage name, a nullary predicate, anything answering
`===`, or nothing. The shapes are not spellings of one value; each needs different
validation, a different check, a different description.

The reflexive fix is a method per question on the host, each re-deriving the shape:
`is_a?(Symbol)` asked in two methods, `end_with?("?")` in three, `respond_to?` probes
in a fourth. The shape is decided N times, the N decisions can disagree, and adding a
shape touches every method. The nil case gets an `if` at the host on top.

## Decision

**Resolve the shape once, into a small family of small classes; the host holds the
instance and delegates.** A base class names the concept; one subclass per shape, a
few lines each, answering only the questions the host actually asks; a `.for` class
method probes the raw input once and returns the right member. The host never
branches on shape again.

- An omitted or nil input is a **member of the family** — a Null Object whose
  answers make the host's code unconditional — never an `if` at the host.
- Validation lives in the family beside the shape it is about (`assert_askable!`
  next to `met?`), so error wording and the shape it names cannot drift apart.
- A same-named `Kernel` function (`Archetype(klass)`, on the `Array()` precedent)
  is added only when the type is built casually at many call sites; a family with
  one caller gets `.for` alone.

The boundary with a **conversion function**: `Podhost.TranscriptionPurposeConfig(value)`
coerces several spellings into *one* canonical value, and a `case` there is right.
When the shapes need different behaviour downstream, it is a family.

The instances:

- **`Archetype`** — `Verbatim` / `Serializable` / `JourneySnapshot` / `Array` plus a
  registry, resolved by `Archetype.for`'s chain; `Archetype()` beside it (ADR-0024).
- **`TestBench::Expectation`** — `Stage` / `Predicate` / `Matcher` / `Anything` behind
  `Walk#continue(expect:)`; `.for` only. Replaced seven private methods on `Walk`
  that between them probed the same Symbol three times.

## Consequences

- This is general guidance for the codebase: the signal is the same shape-check
  appearing in more than one method of one class. Stop there; extract the family
  rather than adding the third conditional.
- The host shrinks to construction plus delegation, and each member is testable on
  its own without driving the host.
- `Retrace`'s target hash (`checkpoint:` / `stage:` / `ends_at:`, branched on by
  `check_contract!`, `apply_target`, and `end_of`) is the next candidate; its stage
  member is where `Expectation::Stage`'s rule and `Retrace#check_stage!`'s become
  one implementation.
