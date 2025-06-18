# Journey Objects

**Note: This document describes a Ruby-language-specific implementation of the Journey Objects pattern. The core concepts are language-agnostic, but the syntax, examples, and specific implementation details (such as Pattern matching with `===`) are Ruby-specific.**

A Journey Object (or simply *Journey*) represents a distinct named non-transactional business domain task or process which consists  of one or more sequential steps, activities, or decisions (collectively known as *actions*). It is considered non-transactional because any of the actions may:
- take a non-trivial or indeterminate amount of time
- fail temporarily, recoverably, or non-recoverably
- pend on some external state or resource availability (e.g. for a certain amount of wall-clock time to pass, or for a pooled connection to become available)
- require an external, possibly user-provided decision
- produce or change persistent artifacts as a side-effect (e.g. database records other than the Journey object itself, files in block storage, S3 assets, or user-visible output). These changes in the wider system may not be possible to "roll back" transactionally.
- Consume limited resources, such as usage towards an API quota
An instance of a Journey represents a specific and unique instance of that process being performed. E.g. an instance of `InboxLoadJourney` might represent "the inbox load initiated by user Bob Smith clicking the Load button at 8:20AM Central". By definition, a given individual Journey cannot be "reset" or "re-used" for another repetition of the same task. Attempting to do so is an error. In this sense, Journeys are "disposable objects".

Note however that it may be necessary for a single unique long-lived Journey to be represented by more than one in-memory object instance over time, as the Journey state is persisted and reloaded from  storage. For this reason, part of the Journey specification is that a Journey must be able to provide a serializable "snapshot" of itself that contains all information needed to reconstitute a new object in the same state. This snapshot must not include references to any ephemeral resources such as filehandles or database connections.

## Why

Journeys are are an attempt after decades of software development to address some of testing and debuggins objects that model business processes and workflows.

### Externalize Dependencies

TODO...

### Flatten Nested Logic

TODO...

### Linearize Inputs and Outputs

TODO...

## Using a Journey

The canonical "shape" of using a Journey looks like this (Ruby syntax):

```ruby
guidance = {}
while (waypoint = inbox_load.proceed(guidance))
  case waypoint[:status]
  when :pending
    # satisfy waypoint[:needs], waypoint[:conditions], waypoint[:cues], 
    # or waypoint[:choices], and continue
  when :progress
    # update UI with progress at a natural pausing point
    # choose to continue forward or not
  when :sojourn
    # push a new sub-Journey onto the stack and orchestrate it until finished
  when :setback
    # handle transient failures and errors. 
    # Notes: fatal errors result in finishing and a falsey result.
end
```

The code / process responsible for "running" the Journey in this way is referred to as a "guide".

## Waypoints

See [Waypoints](./WAYPOINTS.md)

## Guidance

See [Guidance](./GUIDANCE.md)

## Conditions

See [Conditions](./CONDITIONS.md)

## Cues and External Actions

See [Cues and External Actions](./CUES.md)

## Choices and Decisions

See [Choices and Decisions](./CHOICES.md)

## Out-of-Band Commands

See [Out-of-Band Commands](./COMMANDS.md)

## Patterns

See [Patterns](./PATTERNS.md)

## Journey Identifiers and Paths

See [Journey Identifiers and Paths](./IDENTIFIERS.md)
## Isolation

One of the fundamental guides of Journey design is that they should provide true dependency isolation, for both purposes of testing and of production flexibility. This includes isolation from concerns that would usually be implicit, such as the passage of. Where other business process abstractions might "pull" in what they need implicitly, Journeys always stop and ask for what they need from the wider world with symbolic names. Even clock time is requested, not relied-upon.

This means that testing a Journey can be extremely linear, without a need to "cue up" implicit dependencies like database records or global mock objects to respond in a certain way.

## Guides

See [Guides](./GUIDES.md)

## Prior Art and Alternatives

### Saga Pattern

The biggest difference from the Saga pattern is probably that Journeys are not at all concerned with rollback. Rollback management is not in scope.

### Coroutines

Journeys are comparable to coroutines, although they do not specify any specific parallelism model. Instead, a Guide serves as a "scheduler" and provides for swappable strategies.

## TBD: Considerations for Needs

- Need names may indicate structure/hierarchy. This is structure *within* the Journey, not in the wider system. E.g. if there is a sub-Journey `connection_test`, it may come back with a need for `connection_test/account_login;for_email=steve@example.org`.
	- Should the operator of the Journey see this structure??
- At each break, a Journey exposes one or more needs and accepts, not just one
- A need may have a controlled/canonical name e.g. `$time`
- A need may want to be satisfied with a new, unique instance of that thing distinct from the last time there was a need with that key
- A need may be for 0..N or 1...N of a thing rather than just one
	- OTOH this could be handled as an "accept"; the Journey could keep coming back as ready for more