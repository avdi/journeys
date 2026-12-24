# Journeys — Architecture Decision Records

Each ADR records one architectural decision the Journey framework rests on: the
context that forced it, the decision itself, and its consequences. Together they are
the framework's constitution — the invariants a change is checked against, and the
explanation of why every seam is shaped the way it is rather than some other way.

Read [ADR-0001](0001-a-process-is-a-journey.md) and then
[ADR-0026](0026-every-input-and-output-is-named.md) first: reifying the process and
naming its boundary are the two moves the rest build on, in that order. The
[guide](../guide/README.md) shows each decision in working code.

## Index

| ADR | Decision |
|---|---|
| [0001](0001-a-process-is-a-journey.md) | A process is a Journey — a noun-ified process object that is its own record |
| [0002](0002-registers-itinerary-transactional-step.md) | Registers, itinerary, and the transactional step |
| [0003](0003-terminality-is-declared.md) | Terminality is declared, never inferred — from either side |
| [0004](0004-a-boundary-is-a-consistency-point.md) | A stage boundary is a consistency point |
| [0005](0005-needs-substitute-collaborators-never-authority.md) | Needs: every world input crosses a seam — and seams substitute collaborators, never authority |
| [0006](0006-enactments.md) | Enactments: every outbound effect is declared, mediated, and recorded |
| [0007](0007-the-mediation-convention.md) | A macro adds names; it never replaces one |
| [0008](0008-snapshots.md) | Snapshots: state round-trips, control re-derives — and content lives in flight |
| [0009](0009-snapshot-schema-versioning.md) | Snapshot schema versioning: restore never guesses |
| [0010](0010-persistence-is-an-observation.md) | Persistence is an observation |
| [0011](0011-listeners-describe-never-decide.md) | Listeners describe; they never decide |
| [0012](0012-excursions.md) | Excursions: a sub-journey is driven through the parent's own seams |
| [0013](0013-outfits-are-derived-never-manufactured.md) | Outfits are derived, never manufactured |
| [0014](0014-a-childs-trouble-is-the-owners-to-interpret.md) | A child's trouble is the owner's to interpret |
| [0015](0015-guides.md) | Guides: middleware is a journey wrapping a journey |
| [0016](0016-succession.md) | Succession: `relay` hands work on and does not return |
| [0017](0017-detachments.md) | Detachments: `detach` returns a handle, `rejoin` takes the outcome |
| [0018](0018-the-tree-walk-belongs-to-the-outfit.md) | The tree walk belongs to the outfit |
| [0019](0019-mail.md) | Mail: journeys talk to each other through a courier |
| [0020](0020-waits.md) | Waits: waiting is a fourth outcome |
| [0021](0021-the-fiber-outfit.md) | The fiber outfit: suspension only at stage boundaries |
| [0022](0022-durable-journeys-need-durable-authority.md) | A durable journey may act only on authority that is itself durable |
| [0023](0023-the-framework-host-boundary.md) | The framework/host boundary: Journey owns its own tree |
| [0024](0024-archetypes.md) | Archetypes: `===` is the floor for slot appropriateness |
| [0025](0025-delegation-over-module-extraction.md) | Break up big classes by delegation, not module extraction |
| [0026](0026-every-input-and-output-is-named.md) | Every input and output is named |
| [0027](0027-a-many-shaped-input-resolves-once.md) | A many-shaped input resolves once, into a class family |
| [0028](0028-a-starting-state-is-earned-by-walking.md) | A starting state is earned by walking; every seam has one bench |
| [0029](0029-a-bound-is-where-a-drive-stops.md) | A bound is where a drive stops |
| [0030](0030-a-scout-starts-isolated.md) | A scout starts isolated; integration is asked for, never inferred |
| [0032](0032-the-root-of-a-drive-is-named-on-every-event-it-causes.md) | The root of a drive is named on every event it causes |
| [0033](0033-a-durable-journey-is-persisted-by-a-mapping-to-its-row-or-record.md) | A durable journey is persisted by a mapping to its row or record |
| [0034](0034-a-journey-is-durable-where-its-class-has-a-haven.md) | A journey is durable where its class has a haven |
| [0035](0035-the-activerecord-haven.md) | The ActiveRecord haven |
| [0036](0036-a-long-journey-may-be-long.md) | A long journey may be long: split it only along a real seam (an excursion or a collaborator) |
| [0037](0037-needs-are-facts-companions-are-how-they-are-answered.md) | Needs are facts; companions are how they are answered |
| [0038](0038-instance-identity-and-freshness.md) | Instance identity and freshness: every crossing has an address |
| [0039](0039-a-gate-applied-to-every-access-sits-in-front-of-the-resource.md) | If a gate must be applied consistently to every access to a resource, put the gate in front of the resource |
| [0040](0040-time-and-randomness-are-named-needs-a-spec-owns-its-clock.md) | Time and randomness are named needs; a spec owns its clock |
| [0041](0041-enactments-are-one-way.md) | Enactments are one-way; a result the journey reads is a need or a transact |
| [0042](0042-a-journey-is-the-object-for-a-process.md) | Concepts are objects; a journey is the object for a process |
| [0043](0043-production-diagnostics-are-tallied-not-silent.md) | Production diagnostics are tallied, not silent |
| [0044](0044-a-companion-is-how-a-fact-is-answered-never-a-way-to-read-the-world-unseen.md) | A companion is how a fact is answered, never a way to read the world unseen |
| [0045](0045-a-chapter-leaves-as-a-held-excursion.md) | A chapter leaves its journey as a held excursion, in one move |

## Drafts and reserved numbers

These documents are unresolved and non-normative. One reserves a stable number
for discussion; the others hold no number yet, because claiming the next free
slot would collide with ADRs already in flight on other branches.

| Reserved number | Draft |
|---|---|
| [0031-DRAFT](0031-DRAFT-a-reversal-is-a-journey-never-a-hook.md) | A reversal is a Journey, never a hook |
| *(none yet)* | [A line's signal decides whether an excursion departs](DRAFT-a-lines-signal-decides-whether-an-excursion-departs.md) |
| *(none yet)* | [A held child earns a declaration, and then durability](DRAFT-excursion-extraction-path.md) |
