# Journey Objects

A Journey Object (or simply *Journey*) represents a distinct named non-transactional business domain task or process which consists  of one or more sequential steps, activities, or decisions (collectively known as *actions*). It is considered non-transactional because any of the actions may:
- take a non-trivial or indeterminate amount of time
- fail temporarily, recoverably, or non-recoverably
- pend on some external state or resource availability (e.g. for a certain amount of wall-clock time to pass, or for a pooled connection to become available)
- require an external, possibly user-provided decision
- produce or change persistent artifacts as a side-effect (e.g. database records other than the Journey object itself, files in block storage, S3 assets, or user-visible output). These changes in the wider system may not be possible to "roll back" transactionally.
- Consume limited resources, such as usage towards an API quota
An instance of a Journey represents a specific and unique instance of that process being performed. E.g. an instance of `InboxLoadJourney` might represent "the inbox load initiated by user Bob Smith clicking the Load button at 8:20AM Central". By definition, a given individual Journey cannot be "reset" or "re-used" for another repetition of the same task. Attempting to do so is an error. In this sense, Journeys are "disposable objects".

Note however that it may be necessary for a single unique long-lived Journey to be represented by more than one in-memory object instance over time, as the Journey state is persisted and reloaded from  storage. For this reason, part of the Journey specification is that a Journey must be able to provide a serializable "snapshot" of itself that contains all information needed to reconstitute a new object in the same state. This snapshot must not include references to any ephemeral resources such as filehandles or database connections.

## Using a Journey

The canonical "shape" of using a Journey looks like this:

```ruby
guidance = {}
while (waypoint = inbox_load.proceed(guidance))
  case waypoint[:status]
  when :pending
    # satisfy waypoint[:needs] and continue
  when :progress
    # update UI with progress at a naturall pausing point
    # choose to continue forward or not
  when :sojourn # descending into a sub-journey
    # ... TBD
  when :setback
    # handle transient failures and errors. 
    # Notes: fatal errors result in finishing and a falsey result.
end
```

The code / process responsible for "running" the Journey in this way is referred to as a "guide".

## Waypoints

A Waypoint is a dictionary / hash lookup or compatible object which contains keys for:

- **status**: one of: 
	- `ready` to start
	- `pending` some external `conditions`(s) to be fulfilled (listed in` waypoint[:conditions]`); and/or some named resource(s) to be `provide`d (listed in `waypoint[:needs]`); and/or external actions to be invoked (listed in `waypoint[:cues]`); and or a `decision` to be issued for options listed in `waypoint[:alternatives]`
	- `sojourn`: a sub-journey is ready to start or in progress; see its status
	- `progress`: paused to report progress at some natural breaking point. Such as finishing one iteration, or having expended a certain amount of time waiting on I/O. Specifics found in `waypoint[:report]`.
	- `setback`: a non-fatal problem has arisen. Details in `waypoint[:problem]`.
	- `failure`: a non-recoverable problem has arisen. Details in `waypoint[:problem]`.
- **path**: the current Journey Path, e.g. `inbox_load[joe@example.org]/email_fetch[joe@example.org,12345]`
- **needs** that must be `provide`d before the journey can continue. Needs are about **obtaining** specific resources or results.
- **accepts**: a list of named resources (similar to `needs`) that *may* be `provide`d  to influence further processing, but which are not blocking.
- **conditions** that must be `satisfy`-d. Conditions are about **waiting** for external state to become true.
- **cues** for side-effecting operations to be performed on behalf of the journey. Each cue is a dictionary containing an `action` key and optionally a `token` key for coordination. See [Cues and External Actions](#cues-and-external-actions) for details.
- **report**: information about what has been done for the `progress`  status.
- **problem**: corresponding to `setback` or `failure`.
- **sojourn**: 
  - **identifier**: A valid Journey Identifier, e.g. `email_fetch[joe@example.org,12345]`.
  - **journey**: a Journey object matching the identifier. Note that this attribute is considered "advisory": in most cases this is the object that will be used, but the Guide does have the opportunity to ignore it e.g. for testing purposes.
- **notes**: loosely structured ephemeral info about the 

## Guidance

Guidance is issued with e.g. `my_journey.proceed(my_next_guidance)`. It may contain:

- `provide`: a map of named `needs` to resources (objects) that satisfy that need. Keys can also be those found int he `waypoint[:accepts]` map.
- `satisfy`: a map of symbolic values and tokens referenced in `waypoint[:conditions]` that have been evaluated; mapped to their current values or status. E.g. `{ "$current_time" => <timestamp>, "backup_001" => { status: "complete", success: true } }`
- `dispositions`: A list of cue dispositions, each containing the `token` (if provided when the cue was issued), `disposition` status (e.g. `success`, `skipped`, `started`, `failed`), and other relevant outcome information. Used to satisfy token-based needs declared by the Journey.
- `decision`
- `command`: a means to deliver side-channel instructions (vocabulary TBD) such as instructing a Journey to release resources in preparation for orderly shutdown.

## Conditions

See [Conditions](./CONDITIONS.md)

## Cues and External Actions

See [Cues and External Actions](./CUES.md)

## Journey Identifiers

Every Journey must have a unique `identifier`, of the form `name[<disambiguation>]` accessed as `my_journey.identifier`. Identifier combines a meaningful name along with the attributes that make this Journey distinct from others of the same name. Examples:

- `inbox_load[joe@example.org]`
- `email_fetch[joe@example.org,12345]`
- `db_clean[54321]`

Each Journey determines what attributes to put between the brackets and in what order, and how to interpret them. But they must uniquely identify the journey and be sufficient to look up or create the Journey.

If a Journey is ephemeral and cannot be looked-up or reconstituted in any way, it is identified with empty brackets:

`inbox_test[]`

## Journey Paths

The Guide will receive sojourn waypoints with an identifier indicating the nesting in UNIX path style, such as:

`inbox_load[joe@example.org]/email_fetch[joe@example.org,12345]`
## Isolation

One of the fundamental guides of Journey design is that they should provide true dependency isolation, for both purposes of testing and of production flexibility. This includes isolation from concerns that would usually be implicit, such as the passage of. Where other business process abstractions might "pull" in what they need implicitly, Journeys always stop and ask for what they need from the wider world with symbolic names. Even clock time is requested, not relied-upon.

This means that testing a Journey can be extremely linear, without a need to "cue up" implicit dependencies like database records or global mock objects to respond in a certain way.

## Guides

Any code that orchestrates a Journey's progress can be called a "guide". But there can also be various kinds of Guide implemented as named classes, such as a TestGuide (for testing a Journey) or a ReplGuide (for interactively exercising a Journey)

## Interactive Journeys

A major goal for Journeys is that for manual testing it should be possible to pair them with an interactive REPL-style "guide" where control returns to the user prompt at each waypoint.

## Composability

Journeys can defer to sub-journeys (called "sojourns") in such a way that their yields to the guide are "flattened". 

## Prior Art and Alternatives

### Saga Pattern

The biggest difference from the Saga pattern is probably that Journeys are not at all concerned with rollback. Rollback management is not in scope.

## TBD: Considerations for Needs

- Needs have keys
- Their name may indicate structure/hierarchy. This is structure *within* the Journey, not in the wider system. E.g. if there is a sub-Journey `connection_test`, it may come back with a need for `connection_test/account_login;for_email=steve@example.org`. 
	- Should the operator of the Journey see this structure??
- There are needs and "accepts" which are optional
- At each break, a Journey exposes one or more needs and accepts, not just one
- A need may have a controlled/canonical name e.g. `$time`
- A need may want to be satisfied with a new, unique instance of that thing distinct from the last time there was a need with that key
- A need may be for 0..N or 1...N of a thing rather than just one
	- OTOH this could be handled as an "accept"; the Journey could keep coming back as ready for more
- A need should be paired with a pattern object which can provide more information about the object needed. The most obvious type of pattern object is a Class.