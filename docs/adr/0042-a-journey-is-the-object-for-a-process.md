# ADR-0042 — Concepts are objects; a journey is the object for a process

**Status:** proposed

## Context

[ADR-0001](0001-a-process-is-a-journey.md) makes a process a journey. Its floor says which
classes count as processes: a class that touches the world, or one driven by a journey that
does. It says nothing about the other concepts in a codebase, and that is where service
objects collect. A scan of a large host application found service objects in these shapes:

- **A value hidden behind a verb.** A class holds an input to answer one method about it,
  where the answer was the concept (`PrivacyDigest#digest`, before `PrivacyDigest` became
  the digest).
- **A builder beside its value.** For example, `Admin::FeedbackStats.new(window:).call`
  answering a `FeedbackStats::Result`.
- **A procedure in class clothing.** A `call` reads, checks and writes, with a retry story
  in its comments (`AccountPurge::RunAnonymization`). Some are handed in
  as a callable.
- **A collaborator that holds two effects** for a journey's stage (`DuplicateRetirement`).
- **Verb-shaped satellites** squeezed out of a long journey to satisfy
  `Metrics/ClassLength` (`EpisodeImport::SuccessReport` and its siblings), against
  [ADR-0036](0036-a-long-journey-may-be-long.md).

Each was written by someone reaching for a place to put behaviour and finding no rule that
said where.

## Decision

**Every concept is an object. A journey is the kind of object that models a process
concept; values and other plain objects model the rest. A function lives with its data or
on a domain module.**

A codebase has many concepts. The ones that are processes or workflows (ADR-0001's floor:
work that touches the world, in steps) are modelled as journeys. A journey is not an
alternative to an object; it is the object a process concept gets. So the question for any
behaviour is which concept it belongs to, and what kind of concept that is. A procedure in
class clothing is a process concept modelled in the wrong kind of object: a verb-named
class with a `call`, where a journey belongs.

- **Concepts are extracted.** Something that can be named and explained alone becomes a
  class whose instance is the thing, constructed and then used. The name a result is
  assigned to is the first place to look for one.
- **A value constructs itself.** A class method on the value is its constructor. No
  separate class or function exists only to build a value.
- **`.of`, `.for`, `.to` and their kin return an instance.** A function that answers data
  is a private method where it is used. If there is no room there, or it has more than one
  caller, it goes on a module named for its domain, never for its category.
- **Functions and procedures in class clothing are not written.** That means a thin class
  built and sent one message in the same expression, or a class-level `self.call`.
- **`.call` is the protocol of a pluggable algorithm or policy**: an object built
  elsewhere and called on a different line. A method object, meaning one public method over
  private helpers, is acceptable when it is a function. A function does not touch the
  world; it reads only its input.
- **A procedure decomposed into helpers is a process concept, so its object is a
  journey**, under ADR-0001's floor. That includes one that runs inline in a controller
  and one handed in as a callable: a procedure beats the pluggable allowance. A
  collaborator that only sequences effects is not a concept of its own; it dissolves into
  the journey that owns the effects, as one-line handovers
  ([ADR-0041](0041-enactments-are-one-way.md)).
- **A decomposed procedure goes, in order of preference:** a journey, then the value that
  names the concept, then the row set or ActiveRecord class, last. Ordinary model
  behaviour (scopes, validations, associations) is unaffected.
- **A `Scan`/`Scanner` is a process that is stepped.** A one-shot walk is a function of
  its input, and its result is the concept.
- **Long journeys may be long, and excursing is pushed harder.** That stands at least
  until a design for segmenting long journeys is settled (ADR-0036). A size offense is a
  prompt to find an excursion seam, never a reason to extract a verb-shaped helper, and
  satellites extracted for that reason are folded back.
- **The framework follows the same philosophy.** `lib/journey` is in scope. How each case
  bootstraps without regress is a design question for that case, not a reason to exempt
  it.

Projects without the framework approximate journeys lightly; the agent-infra baseline
guidance on decomposed procedures says how.

**Project conventions.** These are this repository's conventions, not part of the decision:

- a function namespace declares its functions with `module_function`;
- access modifiers prefix the definition (`private_class_method def`);
- the service-object lint's tells for a sole method that restates the class name, and for
  a class every caller builds only to send one message, and for a front door: a class
  method whose whole body is `new(...).message`, a function in a constructor's clothes
  even when private helpers sit behind the message.

## Consequences

- [Chapter 13 of the guide's advanced part](../guide/advanced/13-decomposition.md#what-stays-a-plain-object) teaches these rules with
  examples from this repository, and gives the reviewer's checklist.
- `spec/lint/no_new_service_objects_spec.rb` flags the mechanical shapes. It exempts a
  method object by counting private helpers, and holds the existing service objects on a
  shrink-only allowlist. It cannot tell a function from a procedure, so a decomposed
  procedure passes it as a method object. That judgement stays with review.
- The service objects already written are reshaped one at a time, each into the kind of
  object its concept calls for. A host-visible name, such as an admin stats `Result` that a
  host builds, stays resolvable by alias.
- ADR-0001's floor decides whether a concept is a process, and so whether its object is a
  journey; this ADR decides what kind of object every other concept gets, and where
  functions live.
